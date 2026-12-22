import 'dart:async';
import 'dart:typed_data';

import 'package:authenticav/screens/box_firmware_screen.dart';
import 'package:authenticav/services/box_firmware_service.dart';
import 'package:authenticav/services/unit_status_service.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/box_firmware_fixtures.dart';

final _names = {
  'tx-old': 'Stage Laptop',
  'tx-cur': 'Camera 2',
  'rx-old': 'Lobby Screen',
  'rx-off': 'Boardroom Screen',
  'rx-cur': 'Bar Screen',
};

/// Tx: one old stock box, one on the version without the patch.
/// Rx: one old box with the patch, one offline, one up to date with the patch.
List<UnitStatus> _units() => [
  unit('tx-old', tx: true, version: 'A9.19.9', build: '5346', ip: '10.1.1.1'),
  unit('tx-cur', tx: true, version: 'A9.19.11', build: '5353', ip: '10.1.1.2'),
  unit(
    'rx-old',
    version: 'A9.19.9',
    build: '5346',
    ip: '10.1.2.1',
    patch: patchName,
  ),
  unit('rx-off', reachable: false, ip: '10.1.2.2'),
  unit(
    'rx-cur',
    version: 'A9.19.11',
    build: '5353',
    ip: '10.1.2.3',
    patch: patchName,
  ),
];

final _allThree = [
  PickedFile('webfwh.bin', txBytes),
  PickedFile('webfwc.bin', rxBytes),
  PickedFile(patchName, patchBytes),
];

Future<FakePhoneFiles> open(
  WidgetTester tester,
  FakeFwService service, {
  List<UnitStatus>? units,
  Object? unitsError,
  KnownFirmwareList? known,
  Size size = const Size(400, 3000),
  double textScale = 1.0,
  Map<String, String>? names,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final phone = FakePhoneFiles();
  final list = known ?? knownList();
  await tester.pumpWidget(
    MaterialApp(
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
      home: BoxFirmwareScreen(
        service: service,
        loadKnown: () async => list,
        loadUnits: () async {
          if (unitsError != null) throw unitsError;
          return units ?? _units();
        },
        pickFiles: phone.pick,
        nameOf: (u) => (names ?? _names)[u.id] ?? u.ip,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return phone;
}

Future<void> choose(
  WidgetTester tester,
  FakePhoneFiles phone,
  List<PickedFile> files,
) async {
  phone.next = files;
  await tester.ensureVisible(find.text('Choose files'));
  await tester.tap(find.text('Choose files'));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

Finder dialogButton(String label) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, label),
);

Future<void> tapAndConfirm(WidgetTester tester, String update) async {
  await tester.tap(find.text(update));
  await tester.pumpAndSettle();
  await tester.tap(dialogButton('Update'));
  await tester.pump();
  await tester.pump();
}

FwJob _running(String id, String name, {FirmwareKind kind = FirmwareKind.tx}) =>
    job(FwJobState.running, [
      jobDevice(id, FwDeviceState.queued, name: name),
    ], kind: kind);

void main() {
  group('before any file is chosen', () {
    testWidgets('shows the boxes, their version and patch, and nothing to send', (
      tester,
    ) async {
      await open(tester, FakeFwService());
      expect(find.text('Firmware files'), findsOneWidget);
      expect(find.text('Not chosen'), findsNWidgets(3));
      expect(find.text('VTX1 Firmware Update'), findsOneWidget);
      expect(find.text('VRX1 Firmware Update'), findsOneWidget);
      expect(
        find.text('Choose the firmware files above first.'),
        findsNWidgets(2),
      );
      expect(find.text('Stage Laptop'), findsOneWidget);
      expect(find.text('10.1.1.1'), findsOneWidget);
      expect(find.text('Version A9.19.9 (build 5346)'), findsNWidgets(2));
      expect(find.text('No Authentic patch'), findsNWidgets(2));
      expect(find.text('Authentic patch: $patchName'), findsNWidgets(2));
      expect(find.text('No file chosen'), findsNWidgets(4));
      expect(find.text('Offline'), findsOneWidget);
      // Nothing can be ticked or sent.
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .every((c) => c.onChanged == null),
        isTrue,
      );
      final update = tester.widget<FilledButton>(
        find
            .ancestor(
              of: find.text('Update selected').first,
              matching: find.byType(FilledButton),
            )
            .first,
      );
      expect(update.onPressed, isNull);
    });

    testWidgets('a box with no name shows its address', (tester) async {
      await open(tester, FakeFwService(), names: const {});
      expect(find.text('10.1.1.1'), findsWidgets);
    });
  });

  group('choosing files', () {
    testWidgets('the three vendor files each go to their place', (
      tester,
    ) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, _allThree);
      expect(phone.opened, 1);
      expect(find.text('Not chosen'), findsNothing);
      expect(find.text('webfwh.bin\nVersion A9.19.11 (build 5353)'), findsOneWidget);
      expect(find.text('webfwc.bin\nVersion A9.19.11 (build 5353)'), findsOneWidget);
      expect(find.text(patchName), findsOneWidget);
      expect(find.textContaining("Not in this app's list"), findsNothing);
      expect(
        find.text('Installs A9.19.11 (build 5353), then the Authentic patch.'),
        findsNWidgets(2),
      );
      // What each box would get.
      expect(
        find.text('Needs an update: A9.19.9 -> A9.19.11, then the patch'),
        findsNWidgets(2),
      );
      expect(find.text('Needs the Authentic patch'), findsOneWidget);
      expect(find.text('Up to date'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
      expect(boxes, hasLength(5));
      expect(boxes.where((c) => c.onChanged != null), hasLength(3));
    });

    testWidgets('a file that is not firmware is named and not used', (
      tester,
    ) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, [
        PickedFile('photo.jpg', Uint8List.fromList([0xff, 0xd8, 0xff])),
        PickedFile('webfwc.bin', rxBytes),
        const PickedFile.unreadable('cloud.bin', 'The file could not be read.'),
      ]);
      expect(find.text('Some files could not be used:'), findsOneWidget);
      expect(
        find.text(
          '\u2022 photo.jpg: This is not a firmware file for VTX1 or VRX1 '
          'boxes.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('\u2022 cloud.bin: The file could not be read.'),
        findsOneWidget,
      );
      // The good file was still taken.
      expect(find.text('webfwc.bin\nVersion A9.19.11 (build 5353)'), findsOneWidget);
      expect(find.text('Not chosen'), findsNWidgets(2));
      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(find.text('Some files could not be used:'), findsNothing);
    });

    testWidgets('an unknown firmware asks for its version', (tester) async {
      final phone = await open(tester, FakeFwService());
      final newer = firmwarePackage(
        'tx',
        script: 'case x in ast1530-h-v?) ;; esac\n',
      );
      phone.next = [PickedFile('webfwh-new.bin', newer)];
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(find.text('Which version is this?'), findsOneWidget);
      expect(find.textContaining('webfwh-new.bin is VTX1 firmware'), findsOneWidget);
      // A wrong version is not taken.
      await tester.enterText(find.byType(TextField), '9.19');
      await tester.tap(find.text('Use this version'));
      await tester.pump();
      expect(find.text('Write it like A9.19.11.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'a9.19.12');
      await tester.tap(find.text('Use this version'));
      await tester.pumpAndSettle();
      expect(find.text('webfwh-new.bin\nVersion A9.19.12'), findsOneWidget);
      expect(
        find.text(
          "Not in this app's list of known files. The version was given by "
          'you.',
        ),
        findsOneWidget,
      );
      // Both Tx boxes are older than A9.19.12 now.
      expect(
        find.text('Needs an update: A9.19.9 -> A9.19.12'),
        findsOneWidget,
      );
      expect(
        find.text('Needs an update: A9.19.11 -> A9.19.12'),
        findsOneWidget,
      );
    });

    testWidgets('cancelling the version leaves the file out', (tester) async {
      final phone = await open(tester, FakeFwService());
      phone.next = [
        PickedFile(
          'odd.bin',
          firmwarePackage('rx', script: 'case x in ast1530-c-v?) ;; esac\n'),
        ),
      ];
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        find.text('\u2022 odd.bin: not used, because no version was given.'),
        findsOneWidget,
      );
      expect(find.text('Not chosen'), findsNWidgets(3));
    });

    testWidgets('two files for one place: the last is used and it is said', (
      tester,
    ) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, [
        PickedFile('first.bin', rxBytes),
        PickedFile('second.bin', rxBytes),
      ]);
      expect(
        find.textContaining(
          'Two files were chosen for VRX1 boxes (first.bin, second.bin). '
          'Using second.bin.',
        ),
        findsOneWidget,
      );
      expect(find.text('second.bin\nVersion A9.19.11 (build 5353)'), findsOneWidget);
    });

    testWidgets('a chosen file can be removed', (tester) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, _allThree);
      await tester.tap(find.byTooltip('Remove Authentic patch'));
      await tester.pump();
      expect(find.text('Not chosen'), findsOneWidget);
      expect(
        find.text('Installs A9.19.11 (build 5353) (no Authentic patch chosen).'),
        findsNWidgets(2),
      );
      // Without the patch, a patched box can't take the firmware alone.
      expect(
        find.text(
          'Has the Authentic patch. Choose the patch file too: the firmware '
          'removes it.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the patch alone goes on boxes that run the known version', (
      tester,
    ) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, [PickedFile(patchName, patchBytes)]);
      expect(
        find.text(
          'Installs the Authentic patch on boxes that run A9.19.11. Choose '
          'the VTX1 firmware to update older boxes too.',
        ),
        findsOneWidget,
      );
      expect(find.text('Needs the Authentic patch'), findsOneWidget); // tx-cur
      expect(
        find.text(
          'Runs A9.19.9. Choose the VTX1 firmware for A9.19.11 too; the patch '
          'goes on A9.19.11.',
        ),
        findsOneWidget,
      );
    });
  });

  group('starting an update', () {
    testWidgets('select all that need an update, confirm, and both files go', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..startResult = _running('tx-old', 'Stage Laptop')
            ..jobs.add(_running('tx-old', 'Stage Laptop'));
      final phone = await open(tester, service);
      await choose(tester, phone, _allThree);
      await tester.tap(find.text('Select all that need an update').first);
      await tester.pump();
      expect(find.text('Update 2 selected'), findsOneWidget);

      await tester.tap(find.text('Update 2 selected'));
      await tester.pumpAndSettle();
      expect(find.text('Update 2 VTX1 boxes?'), findsOneWidget);
      expect(find.text('\u2022 Stage Laptop'), findsOneWidget);
      expect(find.text('\u2022 Camera 2'), findsOneWidget);
      expect(find.text('Each box gets only what it lacks:'), findsOneWidget);
      expect(
        find.text(
          '1. The firmware A9.19.11 (build 5353) (webfwh.bin) on the boxes '
          'that do not run A9.19.11.',
        ),
        findsOneWidget,
      );
      expect(find.text('2. Then the Authentic patch ($patchName).'), findsOneWidget);
      expect(find.textContaining('Do not switch off'), findsOneWidget);
      expect(find.textContaining('Disconnect the boxes'), findsOneWidget);

      // Cancel sends nothing.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.started, isEmpty);

      await tapAndConfirm(tester, 'Update 2 selected');
      final s = service.started.single;
      expect(s.kind, FirmwareKind.tx);
      expect(s.expectedVersion, 'A9.19.11');
      expect(s.deviceIds, ['tx-old', 'tx-cur']);
      expect(s.firmware!.name, 'webfwh.bin');
      expect(s.patch!.name, patchName);
      // Now a job is showing and nothing can be changed.
      expect(find.text('Installing A9.19.11'), findsOneWidget);
      expect(find.text('Stop remaining'), findsOneWidget);
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .every((c) => c.onChanged == null),
        isTrue,
      );
      final chooseButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('Choose files'),
          matching: find.byWidgetPredicate((w) => w is OutlinedButton),
        ),
      );
      expect(chooseButton.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a box that needs only the patch is sent only the patch', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..startResult = _running('tx-cur', 'Camera 2')
            ..jobs.add(_running('tx-cur', 'Camera 2'));
      final phone = await open(tester, service);
      await choose(tester, phone, _allThree);
      await tester.tap(find.text('Camera 2'));
      await tester.pump();
      await tester.tap(find.text('Update 1 selected'));
      await tester.pumpAndSettle();
      expect(find.text('Update 1 VTX1 box?'), findsOneWidget);
      expect(find.text('1. The Authentic patch ($patchName).'), findsOneWidget);
      expect(find.textContaining('The firmware A9.19.11'), findsNothing);
      await tester.tap(dialogButton('Update'));
      await tester.pump();
      await tester.pump();
      final s = service.started.single;
      expect(s.firmware, isNull);
      expect(s.patch, isNotNull);
      expect(s.expectedVersion, 'A9.19.11');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a newer box can be picked by hand and is warned about', (
      tester,
    ) async {
      final service =
          FakeFwService()..startResult = _running('tx-new', 'New');
      final phone = await open(
        tester,
        service,
        units: [unit('tx-new', tx: true, version: 'A9.20.0', ip: '10.1.1.9')],
        names: const {'tx-new': 'New'},
      );
      await choose(tester, phone, [PickedFile('webfwh.bin', txBytes)]);
      expect(
        find.text(
          'Runs a newer version: A9.20.0. Updating takes it back to A9.19.11',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Select all that need an update'));
      await tester.pump();
      expect(find.text('Update selected'), findsNWidgets(2)); // nothing taken
      await tester.tap(find.text('New'));
      await tester.pump();
      await tester.tap(find.text('Update 1 selected'));
      await tester.pumpAndSettle();
      expect(
        find.text('1 of them runs a newer version. It will go back to A9.19.11.'),
        findsOneWidget,
      );
    });

    testWidgets('an unknown file is warned about before sending', (
      tester,
    ) async {
      final phone = await open(tester, FakeFwService());
      phone.next = [
        PickedFile(
          'odd.bin',
          firmwarePackage('tx', script: 'case x in ast1530-h-v?) ;; esac\n'),
        ),
      ];
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'A9.19.12');
      await tester.tap(find.text('Use this version'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stage Laptop'));
      await tester.pump();
      await tester.tap(find.text('Update 1 selected'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("A file is not in this app's list of known files"),
        findsOneWidget,
      );
    });

    testWidgets('shows "Sending the files to the SC-1..." while uploading', (
      tester,
    ) async {
      final gate = Completer<void>();
      final service =
          FakeFwService()
            ..startGate = gate
            ..startResult = _running('tx-old', 'Stage Laptop')
            ..jobs.add(_running('tx-old', 'Stage Laptop'));
      final phone = await open(tester, service);
      await choose(tester, phone, _allThree);
      await tester.tap(find.text('Stage Laptop'));
      await tester.pump();
      await tapAndConfirm(tester, 'Update 1 selected');
      expect(find.text('Sending the files to the SC-1...'), findsOneWidget);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Sending the files to the SC-1...'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('following a job', () {
    testWidgets('reopening during a running job resumes it, with the step', (
      tester,
    ) async {
      final running = job(FwJobState.running, [
        jobDevice(
          'tx-old',
          FwDeviceState.flashing,
          name: 'Stage Laptop',
          step: 'patch',
        ),
        jobDevice('tx-cur', FwDeviceState.queued, name: 'Camera 2'),
      ], patch: patchName);
      final done = job(FwJobState.done, [
        jobDevice(
          'tx-old',
          FwDeviceState.done,
          name: 'Stage Laptop',
          before: 'A9.19.9',
          after: 'A9.19.11',
          message: 'Updated to A9.19.11 with the Authentic patch.',
        ),
        jobDevice(
          'tx-cur',
          FwDeviceState.done,
          name: 'Camera 2',
          before: 'A9.19.11',
          after: 'A9.19.11',
          message: 'Authentic patch installed.',
        ),
      ], patch: patchName);
      final service =
          FakeFwService()
            ..currentJob = running
            ..jobs.add(done);
      await open(tester, service);
      expect(
        find.text('Updating to A9.19.11 with the Authentic patch'),
        findsOneWidget,
      );
      expect(find.text('Installing the patch'), findsOneWidget);
      expect(find.text('Waiting'), findsOneWidget);
      expect(service.jobCalls, 0);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(service.jobCalls, 1);
      expect(find.text('Update finished.'), findsOneWidget);
      expect(find.text('Done  (A9.19.9 -> A9.19.11)'), findsOneWidget);
      expect(
        find.text('Updated to A9.19.11 with the Authentic patch.'),
        findsOneWidget,
      );
      expect(find.text('Authentic patch installed.'), findsOneWidget);
      expect(find.text('Stop remaining'), findsNothing);
      // No more polling once it is over.
      await tester.pump(const Duration(seconds: 9));
      expect(service.jobCalls, 1);
      await tester.tap(find.text('Close').first);
      await tester.pump();
      expect(find.text('Update finished.'), findsNothing);
    });

    testWidgets('a failed box shows the controller message in an error row', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..currentJob = job(FwJobState.failed, [
              jobDevice(
                'tx-old',
                FwDeviceState.failed,
                name: 'Stage Laptop',
                message: 'The box did not answer after it restarted.',
              ),
              jobDevice('tx-cur', FwDeviceState.skipped, name: 'Camera 2'),
            ]);
      await open(tester, service);
      expect(find.text('The update failed on 1 of 2 boxes.'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Not started'), findsOneWidget);
      final message = tester.widget<Text>(
        find.text('The box did not answer after it restarted.'),
      );
      expect(message.style!.color, isNot(AppTheme.textMain));
      final row = find.ancestor(
        of: find.text('The box did not answer after it restarted.'),
        matching: find.byType(Container),
      );
      final hasErrorTint = tester
          .widgetList<Container>(row)
          .any(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).color ==
                    AppTheme.brandErrorBackground,
          );
      expect(hasErrorTint, isTrue);
    });

    testWidgets('"Stop remaining" asks the controller to stop', (tester) async {
      final running = job(FwJobState.running, [
        jobDevice('tx-old', FwDeviceState.flashing, name: 'Stage Laptop'),
      ]);
      final service =
          FakeFwService()
            ..currentJob = running
            ..jobs.add(running);
      await open(tester, service);
      await tester.tap(find.text('Stop remaining'));
      await tester.pump();
      await tester.pump();
      expect(service.cancels, 1);
      expect(
        find.text('Stopping after the boxes being updated now.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a cancelled job explains that unstarted boxes are unchanged', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..currentJob = job(FwJobState.cancelled, [
              jobDevice('tx-old', FwDeviceState.done, name: 'Stage Laptop'),
              jobDevice('tx-cur', FwDeviceState.skipped, name: 'Camera 2'),
            ]);
      await open(tester, service);
      expect(
        find.text('Stopped. Boxes that were not started are unchanged.'),
        findsOneWidget,
      );
    });

    testWidgets('leaving the screen while a job runs stops the polling', (
      tester,
    ) async {
      final running = job(FwJobState.running, [
        jobDevice('tx-old', FwDeviceState.flashing, name: 'Stage Laptop'),
      ]);
      final service =
          FakeFwService()
            ..currentJob = running
            ..jobs.add(running);
      await open(tester, service);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(service.jobCalls, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('problems', () {
    testWidgets('an SC-1 without the feature gets a plain message', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..currentError = const FirmwareFailure(
              FirmwareFailureKind.unsupported,
              'x',
            );
      await open(tester, service);
      expect(
        find.text(
          'This SC-1 needs a software update before it can update box '
          'firmware.',
        ),
        findsOneWidget,
      );
      expect(find.text('VTX1 Firmware Update'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unreachable SC-1 offers Retry', (tester) async {
      final service =
          FakeFwService()
            ..currentError = const FirmwareFailure(
              FirmwareFailureKind.unreachable,
              "Couldn't reach the SC-1 at 10.0.0.9.",
            );
      await open(tester, service);
      expect(find.text("Couldn't reach the SC-1 at 10.0.0.9."), findsOneWidget);
      service.currentError = null;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(find.text('VTX1 Firmware Update'), findsOneWidget);
    });

    testWidgets('boxes that cannot be read show the controller error', (
      tester,
    ) async {
      await open(
        tester,
        FakeFwService(),
        unitsError: const ControllerApiException("Couldn't reach it."),
      );
      expect(find.text("Couldn't reach it."), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a missing list of known files is said, files still work', (
      tester,
    ) async {
      final phone = await open(
        tester,
        FakeFwService(),
        known: const KnownFirmwareList([], 'No list.'),
      );
      expect(find.text('No list.'), findsOneWidget);
      // A vendor file is then read like any other and asks for its version.
      phone.next = [PickedFile('webfwc.bin', rxBytes)];
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      expect(find.text('Which version is this?'), findsOneWidget);
    });

    testWidgets('422 shows every reason', (tester) async {
      final service =
          FakeFwService()
            ..startError = const FirmwareFailure(
              FirmwareFailureKind.rejected,
              'The SC-1 did not start the update:',
              reasons: ['10.1.1.1: Box is offline', 'Wrong kind of box'],
            );
      final phone = await open(tester, service);
      await choose(tester, phone, _allThree);
      await tester.tap(find.text('Stage Laptop'));
      await tester.pump();
      await tapAndConfirm(tester, 'Update 1 selected');
      expect(find.text('The SC-1 did not start the update:'), findsOneWidget);
      expect(find.text('\u2022 10.1.1.1: Box is offline'), findsOneWidget);
      expect(find.text('\u2022 Wrong kind of box'), findsOneWidget);
      // Nothing is running, so the installer can try again.
      expect(find.text('Update 1 selected'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(find.text('The SC-1 did not start the update:'), findsNothing);
    });

    testWidgets('409 shows the update that is already running', (tester) async {
      final service = FakeFwService();
      final phone = await open(tester, service);
      await choose(tester, phone, _allThree);
      final other = _running(
        'rx-old',
        'Lobby Screen',
        kind: FirmwareKind.rx,
      );
      service
        ..startError = const FirmwareFailure(
          FirmwareFailureKind.busy,
          'Another firmware update is already running on this SC-1. Wait for '
          'it to finish.',
        )
        ..currentJob = other
        ..jobs.add(other);
      await tester.tap(find.text('Stage Laptop'));
      await tester.pump();
      await tapAndConfirm(tester, 'Update 1 selected');
      expect(
        find.textContaining('Another firmware update is already running'),
        findsOneWidget,
      );
      expect(find.text('Installing A9.19.11'), findsOneWidget);
      expect(
        find.text('Another firmware update is running. Wait for it to finish.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('losing contact while polling is shown and polling goes on', (
      tester,
    ) async {
      final service =
          FakeFwService()
            ..currentJob = job(FwJobState.running, [
              jobDevice('tx-old', FwDeviceState.flashing, name: 'Stage Laptop'),
            ])
            ..jobError = const FirmwareFailure(
              FirmwareFailureKind.unreachable,
              'x',
            );
      await open(tester, service);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
      }
      expect(find.textContaining('lost contact with the SC-1'), findsOneWidget);
      expect(service.jobCalls, 3);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('layout', () {
    final running = job(FwJobState.running, [
      jobDevice(
        'tx-old',
        FwDeviceState.uploading,
        name: 'A very long box name that goes on and on in the lobby',
        step: 'firmware',
      ),
      jobDevice(
        'tx-cur',
        FwDeviceState.failed,
        name: 'Camera 2',
        message:
            'The box restarted, but its web page does not show the Authentic '
            'patch webfw_TXRX_patch_261021-dhcp.bin (it shows no patch). '
            'Check the box.',
      ),
    ], patch: 'webfw_TXRX_patch_261021-dhcp.bin');

    for (final scale in [1.0, 1.3]) {
      testWidgets('no overflow at 360 dp wide, text scale $scale', (
        tester,
      ) async {
        final service =
            FakeFwService()
              ..currentJob = running
              ..jobs.add(running);
        await open(
          tester,
          service,
          size: const Size(360, 800),
          textScale: scale,
          names: {
            ..._names,
            'tx-old': 'A very long box name that goes on and on in the lobby',
          },
        );
        expect(tester.takeException(), isNull);
        for (var i = 0; i < 10; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -400));
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('files and boxes fit at 360 dp, text scale $scale', (
        tester,
      ) async {
        final phone = await open(
          tester,
          FakeFwService(),
          size: const Size(360, 800),
          textScale: scale,
        );
        await choose(tester, phone, [
          ..._allThree,
          PickedFile('a-photo-with-a-very-long-name-from-the-phone.jpg', Uint8List(3)),
        ]);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pump();
        await tester.tap(find.text('Select all that need an update').first);
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -400));
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      });
    }

    testWidgets('touch targets are at least 48 dp', (tester) async {
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, _allThree);
      for (final label in ['Select all', 'Select all that need an update']) {
        final size = tester.getSize(
          find
              .ancestor(
                of: find.text(label).first,
                matching: find.byType(TextButton),
              )
              .first,
        );
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
      expect(
        tester.getSize(find.byType(CheckboxListTile).first).height,
        greaterThanOrEqualTo(48),
      );
      for (final tip in [
        'Remove VTX1 firmware',
        'Remove VRX1 firmware',
        'Remove Authentic patch',
      ]) {
        final size = tester.getSize(find.byTooltip(tip));
        expect(size.height, greaterThanOrEqualTo(48), reason: tip);
        expect(size.width, greaterThanOrEqualTo(48), reason: tip);
      }
      for (final label in ['Choose files', 'Update selected']) {
        final size = tester.getSize(
          find
              .ancestor(
                of: find.text(label).first,
                matching: find.byWidgetPredicate(
                  (w) => w is FilledButton || w is OutlinedButton,
                ),
              )
              .first,
        );
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
    });

    testWidgets('boxes and files are announced with what they are', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final phone = await open(tester, FakeFwService());
      await choose(tester, phone, _allThree);
      expect(
        find.bySemanticsLabel(
          RegExp('Stage Laptop.*10.1.1.1.*Needs an update', dotAll: true),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          RegExp('VRX1 firmware: webfwc.bin, Version A9.19.11'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('VTX1 Firmware Update')),
        findsWidgets,
      );
      handle.dispose();
    });
  });
}
