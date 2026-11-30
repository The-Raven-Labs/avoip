import 'dart:async';

import 'package:authenticav/screens/sc1_update_screen.dart';
import 'package:authenticav/services/phone_bluetooth.dart';
import 'package:authenticav/services/sc1_ble_setup.dart';
import 'package:authenticav/services/sc1_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sc1_update_fixtures.dart';

/// No Bluetooth in a test: it finds nothing and touches no platform plugin.
class NoBluetooth extends Sc1BleSetup {
  int scans = 0;

  @override
  Future<void> scan({Duration timeout = const Duration(seconds: 15)}) async {
    scans++;
  }

  @override
  Future<void> dispose() async {}
}

/// A phone whose Bluetooth state the test controls.
class FakePhoneBluetooth implements PhoneBluetoothSource {
  FakePhoneBluetooth(this._current, {this.canAskToTurnOn = true});

  PhoneBluetooth _current;
  final _changes = StreamController<PhoneBluetooth>.broadcast();
  int asked = 0;

  @override
  final bool canAskToTurnOn;

  @override
  Stream<PhoneBluetooth> get states async* {
    yield _current;
    yield* _changes.stream;
  }

  void change(PhoneBluetooth state) {
    _current = state;
    _changes.add(state);
  }

  @override
  Future<void> askToTurnOn() async {
    asked++;
    change(PhoneBluetooth.on); // the person said yes
  }
}

Future<NoBluetooth> open(
  WidgetTester tester, {
  FakePhoneBluetooth? phone,
  Future<Sc1UpdatePackage?> Function()? loadPackage,
  Future<PickedUpdate?> Function()? pickPackage,
}) async {
  final ble = NoBluetooth();
  await tester.pumpWidget(
    MaterialApp(
      home: Sc1UpdateScreen(
        ble: ble,
        bluetooth: phone ?? FakePhoneBluetooth(PhoneBluetooth.on),
        loadPackage: loadPackage ?? () async => null,
        pickPackage: pickPackage ?? () async => null,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ble;
}

void main() {
  group('the phone\'s Bluetooth', () {
    testWidgets('is on: the app looks for an SC-1', (tester) async {
      final ble = await open(tester);

      expect(find.text('Bluetooth is on on this phone'), findsOneWidget);
      expect(find.text('Controllers nearby'), findsOneWidget);
      expect(find.textContaining('No SC-1 found'), findsOneWidget);
      expect(find.text('Scan again'), findsOneWidget);
      expect(ble.scans, 1);
    });

    testWidgets('is off: says so, and looks only once it is switched on', (
      tester,
    ) async {
      final phone = FakePhoneBluetooth(PhoneBluetooth.off);

      final ble = await open(tester, phone: phone);

      expect(find.text('Bluetooth is off on this phone'), findsOneWidget);
      expect(find.text('Turn Bluetooth on'), findsOneWidget);
      expect(find.text('Controllers nearby'), findsNothing);
      expect(ble.scans, 0);

      phone.change(PhoneBluetooth.on);
      await tester.pumpAndSettle();

      expect(find.text('Controllers nearby'), findsOneWidget);
      expect(find.text('Bluetooth is off on this phone'), findsNothing);
      expect(ble.scans, 1);
    });

    testWidgets('can be switched on from the app where the phone allows it', (
      tester,
    ) async {
      final phone = FakePhoneBluetooth(PhoneBluetooth.off);
      final ble = await open(tester, phone: phone);

      await tester.tap(find.text('Turn Bluetooth on'));
      await tester.pumpAndSettle();

      expect(phone.asked, 1);
      expect(find.text('Controllers nearby'), findsOneWidget);
      expect(ble.scans, 1);
    });

    testWidgets('on an iPhone the person is told where to switch it on', (
      tester,
    ) async {
      await open(
        tester,
        phone: FakePhoneBluetooth(PhoneBluetooth.off, canAskToTurnOn: false),
      );

      expect(find.text('Turn Bluetooth on'), findsNothing);
      expect(find.textContaining('Control Center'), findsOneWidget);
    });

    testWidgets('the app may not use it: says what to allow', (tester) async {
      final ble = await open(
        tester,
        phone: FakePhoneBluetooth(PhoneBluetooth.notAllowed),
      );

      expect(find.text('The app is not allowed to use Bluetooth'), findsOneWidget);
      expect(find.textContaining('Nearby devices'), findsOneWidget);
      expect(ble.scans, 0);
    });

    testWidgets('the phone has none: says so', (tester) async {
      await open(tester, phone: FakePhoneBluetooth(PhoneBluetooth.missing));

      expect(find.text('This phone has no Bluetooth'), findsOneWidget);
    });

    test('adapter states map to what the person is told', () {
      expect(phoneBluetoothFrom(BluetoothAdapterState.on), PhoneBluetooth.on);
      expect(phoneBluetoothFrom(BluetoothAdapterState.off), PhoneBluetooth.off);
      expect(
        phoneBluetoothFrom(BluetoothAdapterState.turningOff),
        PhoneBluetooth.off,
      );
      expect(
        phoneBluetoothFrom(BluetoothAdapterState.unauthorized),
        PhoneBluetooth.notAllowed,
      );
      expect(
        phoneBluetoothFrom(BluetoothAdapterState.unavailable),
        PhoneBluetooth.missing,
      );
      expect(
        phoneBluetoothFrom(BluetoothAdapterState.turningOn),
        PhoneBluetooth.checking,
      );
      expect(
        phoneBluetoothFrom(BluetoothAdapterState.unknown),
        PhoneBluetooth.checking,
      );
    });
  });

  group('the checks of a connected SC-1', () {
    testWidgets('a tick for what works and a cross for what does not', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Sc1ReadinessList(
              checks: [
                Sc1Check('Bluetooth on the SC-1', true, 'SC1-2063 is connected.'),
                Sc1Check('Update service on the SC-1', false, 'Not available.'),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Bluetooth on the SC-1'), findsOneWidget);
      expect(find.text('Not available.'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
    });
  });

  group('how an update ends', () {
    Future<void> show(WidgetTester tester, Sc1UpdateOutcome outcome) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Sc1UpdateResultCard.outcome(
              outcome,
              packageVersion: const Sc1Version(1, 1, 0),
            ),
          ),
        ),
      );
    }

    testWidgets('success says which version the SC-1 runs now', (tester) async {
      await show(
        tester,
        const Sc1UpdateOutcome(Sc1UpdateResult.success, version: Sc1Version(1, 1, 0)),
      );

      expect(find.text('Update successful'), findsOneWidget);
      expect(find.text('The SC-1 now runs 1.1.0.'), findsOneWidget);
    });

    testWidgets('a rollback says the old version runs again', (tester) async {
      await show(
        tester,
        const Sc1UpdateOutcome(
          Sc1UpdateResult.rolledBack,
          version: Sc1Version(1, 0, 0),
          errorCode: 'health_check_failed',
        ),
      );

      expect(find.text('Update failed, previous version restored'), findsOneWidget);
      expect(find.textContaining('did not start correctly'), findsOneWidget);
      expect(find.textContaining('running 1.0.0 again'), findsOneWidget);
    });

    testWidgets('a refusal says why and that nothing changed', (tester) async {
      await show(tester, const Sc1UpdateOutcome.failed('bad_signature'));

      expect(find.text('Update failed'), findsOneWidget);
      expect(find.textContaining('not signed by Authentic AV'), findsOneWidget);
      expect(find.textContaining('The SC-1 was not changed.'), findsOneWidget);
    });

    testWidgets('an SC-1 that already has this version is told it is up to date, not that it failed', (
      tester,
    ) async {
      await show(tester, const Sc1UpdateOutcome.failed('version_not_newer'));

      expect(find.text('Already up to date'), findsOneWidget);
      expect(find.text('Update failed'), findsNothing);
      expect(find.textContaining('Nothing was changed.'), findsOneWidget);
    });

    testWidgets('a timeout does not claim the SC-1 is unchanged', (tester) async {
      await show(tester, const Sc1UpdateOutcome.failed('timeout'));

      expect(find.textContaining('Check the SC-1 and try again.'), findsOneWidget);
      expect(find.textContaining('was not changed'), findsNothing);
    });

    testWidgets('cancelled', (tester) async {
      await show(tester, const Sc1UpdateOutcome(Sc1UpdateResult.cancelled));

      expect(find.text('Update cancelled'), findsOneWidget);
    });

    testWidgets('the up to date card on its own', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Sc1UpdateResultCard.upToDate('This SC-1 already runs 1.1.0. No update is needed.'),
          ),
        ),
      );

      expect(find.text('Already up to date'), findsOneWidget);
      expect(find.text('This SC-1 already runs 1.1.0. No update is needed.'), findsOneWidget);
    });
  });

  group('the update file', () {
    testWidgets('the one in the app is shown', (tester) async {
      final package = packageOf(2048);

      await open(tester, loadPackage: () async => package);

      expect(find.text('SC-1 software update'), findsOneWidget);
      expect(find.text('Update package: 1.1.0'), findsOneWidget);
      expect(find.textContaining('in this app'), findsOneWidget);
      expect(find.textContaining('Faster scans'), findsOneWidget);
    });

    testWidgets('with none, says how to give one', (tester) async {
      await open(tester);

      expect(find.text('No update file yet'), findsOneWidget);
      expect(find.text('Choose update file from phone'), findsOneWidget);
    });

    testWidgets('one chosen from the phone replaces it', (tester) async {
      final chosen = packageOf(3000);
      await open(
        tester,
        loadPackage: () async => packageOf(2048),
        pickPackage: () async => PickedUpdate('sc1-update-1.1.0.zip', chosen),
      );

      await tester.tap(find.text('Choose update file from phone'));
      await tester.pumpAndSettle();

      expect(find.text('Update package: 1.1.0'), findsOneWidget);
      expect(
        find.textContaining('from your phone: sc1-update-1.1.0.zip'),
        findsOneWidget,
      );
      expect(find.textContaining('in this app'), findsNothing);
    });

    testWidgets('cancelling the chooser changes nothing', (tester) async {
      await open(tester, loadPackage: () async => packageOf(2048));

      await tester.tap(find.text('Choose update file from phone'));
      await tester.pumpAndSettle();

      expect(find.textContaining('in this app'), findsOneWidget);
    });

    testWidgets('a chosen file that is not an update is explained', (
      tester,
    ) async {
      await open(
        tester,
        pickPackage:
            () async =>
                throw const Sc1UpdateFormatException('This file is not a ZIP package.'),
      );

      await tester.tap(find.text('Choose update file from phone'));
      await tester.pumpAndSettle();

      expect(find.text('This update file cannot be used'), findsOneWidget);
      expect(find.text('This file is not a ZIP package.'), findsOneWidget);
    });

    testWidgets('a bundled file that is not an update is explained', (
      tester,
    ) async {
      await open(
        tester,
        loadPackage:
            () async =>
                throw const Sc1UpdateFormatException('The package has no manifest.'),
      );

      expect(find.text('This update file cannot be used'), findsOneWidget);
      expect(find.text('The package has no manifest.'), findsOneWidget);
    });
  });
}
