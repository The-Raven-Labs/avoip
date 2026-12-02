import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:authenticav/services/sc1_update.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sc1_update_fixtures.dart';

/// An SC-1 that follows the protocol, with faults that can be switched on.
class FakeSc1 implements Sc1UpdateTransport {
  FakeSc1({
    this.maxPayload = 100,
    this.ackEvery = 300,
    this.refuseBegin,
    this.finish = Sc1UpdateState.done,
    this.finishError,
    this.dropFrameNumbers = const {},
    this.loseLinkAtBytes,
    this.installed = '1.0.0',
    this.target = '1.1.0',
  });

  @override
  final int maxPayload;
  final int ackEvery;
  final String? refuseBegin; // answer "begin" with this error
  final Sc1UpdateState finish; // done | failed | rolledBack
  final String? finishError;
  final Set<int> dropFrameNumbers; // frames (1-based) that never arrive
  final int? loseLinkAtBytes; // the link drops once this many bytes are held
  final String installed, target;

  final events = StreamController<Sc1UpdateStatus>.broadcast();
  final held = BytesBuilder();
  final frameOffsets = <int>[];
  final controlCommands = <Map<String, Object?>>[];
  String? sha;
  int size = 0;
  int notified = 0;
  int peakInFlight = 0;
  int _frames = 0;
  bool linkLost = false;
  Sc1UpdateState state = Sc1UpdateState.idle;

  Sc1UpdateStatus get snapshot => Sc1UpdateStatus(
    state: state,
    received: held.length,
    size: size,
    version: state == Sc1UpdateState.done ? target : installed,
    target: target,
  );

  /// The SC-1 already holds the first [bytes] of [package], from an earlier try.
  void holdAlready(Sc1UpdatePackage package, int bytes) {
    sha = package.sha256;
    size = package.size;
    held.add(package.bytes.sublist(0, bytes));
    notified = bytes;
    state = Sc1UpdateState.receiving;
  }

  void _emit(Sc1UpdateState next, {String? error}) {
    state = next;
    events.add(
      Sc1UpdateStatus(
        state: next,
        received: held.length,
        size: size,
        version:
            next == Sc1UpdateState.done || next == Sc1UpdateState.rolledBack
                ? (next == Sc1UpdateState.done ? target : installed)
                : installed,
        target: target,
        error: error,
      ),
    );
  }

  @override
  Stream<Sc1UpdateStatus> get statuses => events.stream;

  @override
  Future<Sc1UpdateStatus> readStatus() async {
    if (linkLost) throw const Sc1UpdateLinkLost();
    return snapshot;
  }

  @override
  Future<void> writeControl(Map<String, Object?> command) async {
    controlCommands.add(command);
    if (command['op'] == 'cancel') {
      held.clear();
      sha = null;
      state = Sc1UpdateState.idle;
      return;
    }
    if (refuseBegin != null) {
      _emit(Sc1UpdateState.failed, error: refuseBegin);
      return;
    }
    if (command['sha256'] != sha) {
      held.clear();
      notified = 0;
      sha = command['sha256'] as String;
    }
    size = command['size'] as int;
    _emit(Sc1UpdateState.receiving);
  }

  @override
  Future<void> writeData(Uint8List frame) async {
    if (linkLost) throw const Sc1UpdateLinkLost();
    _frames++;
    if (dropFrameNumbers.contains(_frames)) return;
    final offset = ByteData.sublistView(frame).getUint32(0, Endian.big);
    frameOffsets.add(offset);
    if (offset != held.length) return; // out of order: ignored
    held.add(frame.sublist(Sc1UpdateProtocol.frameHeaderBytes));
    peakInFlight = math.max(peakInFlight, held.length - notified);
    if (loseLinkAtBytes != null && held.length >= loseLinkAtBytes!) {
      linkLost = true;
      events.addError(const Sc1UpdateLinkLost());
      await events.close();
      return;
    }
    if (held.length >= size) {
      _emit(Sc1UpdateState.receiving);
      scheduleMicrotask(() async {
        for (final step in [
          Sc1UpdateState.verifying,
          Sc1UpdateState.installing,
          Sc1UpdateState.restarting,
        ]) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
          _emit(step);
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
        _emit(finish, error: finishError);
      });
    } else if (held.length - notified >= ackEvery) {
      notified = held.length;
      _emit(Sc1UpdateState.receiving);
    }
  }

  @override
  Future<void> close() async {}
}

Sc1UpdateClient clientFor(FakeSc1 sc1, {int window = 1000}) => Sc1UpdateClient(
  sc1,
  window: window,
  stallTimeout: const Duration(milliseconds: 60),
  workTimeout: const Duration(seconds: 3),
);

void main() {
  group('what the package says about itself', () {
    test('is read from the manifest', () {
      final package = Sc1UpdatePackage.parse(zipOf(goodManifest, padding: 10));

      expect(package.version, const Sc1Version(1, 1, 0));
      expect(package.minVersion, const Sc1Version(1, 0, 0));
      expect(package.commit, 'c113330');
      expect(package.notes, 'Faster scans');
      expect(package.sha256, hasLength(64));
      expect(package.size, package.bytes.length);
    });

    test('a file that is not a zip is refused', () {
      expect(
        () => Sc1UpdatePackage.parse(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<Sc1UpdateFormatException>()),
      );
    });

    test('a manifest that is missing, or not for the SC-1, is refused', () {
      final noManifest = ZipEncoder().encodeBytes(
        Archive()..addFile(ArchiveFile.string('readme.txt', 'hi')),
      );
      expect(
        () => Sc1UpdatePackage.parse(Uint8List.fromList(noManifest)),
        throwsA(isA<Sc1UpdateFormatException>()),
      );
      for (final override in <Map<String, Object?>>[
        {'format': 2},
        {'product': 'something-else'},
        {'version': '1.4'},
        {'version': 140},
        {'min_version': 'soon'},
        {'files': <String, Object?>{}},
        {'files': 'controller.tar.gz'},
      ]) {
        expect(
          () => Sc1UpdatePackage.parse(zipOf(goodManifest, override: override)),
          throwsA(isA<Sc1UpdateFormatException>()),
          reason: '$override',
        );
      }
    });

    test('a file over the size an SC-1 takes is refused before it is opened', () {
      expect(
        () => Sc1UpdatePackage.parse(Uint8List(Sc1UpdatePackage.maxBytes + 1)),
        throwsA(isA<Sc1UpdateFormatException>()),
      );
    });

    test('the same bytes always give the same fingerprint', () {
      final bytes = zipOf(goodManifest, padding: 50);

      expect(
        Sc1UpdatePackage.parse(bytes).sha256,
        Sc1UpdatePackage.parse(Uint8List.fromList(bytes)).sha256,
      );
      expect(
        Sc1UpdatePackage.parse(zipOf(goodManifest, padding: 51)).sha256,
        isNot(Sc1UpdatePackage.parse(bytes).sha256),
      );
    });
  });

  group('versions', () {
    test('are compared as numbers', () {
      expect(Sc1Version.tryParse('1.10.0')! > Sc1Version.tryParse('1.9.0')!, true);
      expect(Sc1Version.tryParse('2.0.0')! > Sc1Version.tryParse('1.99.99')!, true);
      expect(Sc1Version.tryParse('1.1.0') == const Sc1Version(1, 1, 0), true);
      expect(Sc1Version.tryParse('1.1.0')! > const Sc1Version(1, 1, 0), false);
      expect(const Sc1Version(1, 2, 3).toString(), '1.2.3');
    });

    test('anything but MAJOR.MINOR.PATCH is not a version', () {
      for (final bad in ['1.4', 'v1.4.0', '1.4.0-rc1', '1.4.x', '', ' 1.4.0']) {
        expect(Sc1Version.tryParse(bad), isNull, reason: bad);
      }
      expect(Sc1Version.tryParse(null), isNull);
      expect(Sc1Version.tryParse(140), isNull);
    });
  });

  group('what to do with a package on an SC-1', () {
    // The package is 1.1.0 and says min_version 1.0.0.
    Sc1UpdateAdvice advise(String? installed, {bool supported = true, int? max}) =>
        adviseSc1Update(
          info: Sc1UpdateInfo(
            supported: supported,
            installed: Sc1Version.tryParse(installed),
            maxBytes: max ?? 0,
          ),
          linked: true,
          package: packageOf(500),
        );

    test('an SC-1 on an older version can be updated', () {
      expect(advise('1.0.0'), Sc1UpdateAdvice.canUpdate);
      expect(advise('1.0.9'), Sc1UpdateAdvice.canUpdate);
    });

    test('an SC-1 that already runs this version is up to date', () {
      expect(advise('1.1.0'), Sc1UpdateAdvice.upToDate);
    });

    test('an SC-1 on a newer version needs nothing', () {
      expect(advise('1.2.0'), Sc1UpdateAdvice.newerOnUnit);
      expect(advise('2.0.0'), Sc1UpdateAdvice.newerOnUnit);
    });

    test('an SC-1 too old for this package needs the earlier update first', () {
      expect(advise('0.9.0'), Sc1UpdateAdvice.needsEarlierUpdate);
    });

    test('an SC-1 whose version is unknown is offered the update', () {
      expect(advise(null), Sc1UpdateAdvice.canUpdate);
    });

    test('a package larger than the SC-1 takes is refused', () {
      expect(advise('1.0.0', max: 100), Sc1UpdateAdvice.tooLarge);
    });

    test('an SC-1 without update support, or no link, or no package', () {
      expect(advise('1.0.0', supported: false), Sc1UpdateAdvice.unsupported);
      expect(
        adviseSc1Update(info: null, linked: true, package: packageOf(500)),
        Sc1UpdateAdvice.unsupported,
      );
      expect(
        adviseSc1Update(
          info: const Sc1UpdateInfo(supported: true),
          linked: false,
          package: packageOf(500),
        ),
        Sc1UpdateAdvice.unsupported,
      );
      expect(
        adviseSc1Update(
          info: const Sc1UpdateInfo(supported: true),
          linked: true,
          package: null,
        ),
        Sc1UpdateAdvice.noPackage,
      );
    });

    test('each answer has its own sentence, with the versions in it', () {
      final package = packageOf(500);
      const installed = Sc1Version(1, 2, 0);

      String say(Sc1UpdateAdvice advice) =>
          Sc1UpdateText.forAdvice(advice, installed: installed, package: package);

      expect(say(Sc1UpdateAdvice.upToDate), contains('already runs 1.2.0'));
      expect(say(Sc1UpdateAdvice.newerOnUnit), contains('newer than this update (1.1.0)'));
      expect(say(Sc1UpdateAdvice.needsEarlierUpdate), contains('1.0.0 or newer'));
      expect(say(Sc1UpdateAdvice.canUpdate), isEmpty);
      for (final advice in Sc1UpdateAdvice.values.where(
        (a) => a != Sc1UpdateAdvice.canUpdate,
      )) {
        expect(say(advice), isNotEmpty);
      }
    });
  });

  group('is a connected SC-1 ready', () {
    List<Sc1Check> checks({
      Sc1UpdateInfo? info = const Sc1UpdateInfo(
        supported: true,
        installed: Sc1Version(1, 0, 0),
      ),
      bool linked = true,
      bool codeRequired = false,
      bool codeAccepted = true,
      int? rssi = -60,
    }) => sc1ReadinessChecks(
      name: 'SC1-2063',
      rssi: rssi,
      info: info,
      updateLinkOpen: linked,
      codeRequired: codeRequired,
      codeAccepted: codeAccepted,
    );

    test('a new SC-1 that can update passes everything', () {
      final list = checks();

      expect(list.map((c) => c.label), [
        'Bluetooth on the SC-1',
        'Update service on the SC-1',
      ]);
      expect(list.every((c) => c.ok), true);
      expect(list.first.detail, 'SC1-2063 is connected (signal -60 dBm).');
      expect(list.last.detail, 'Ready. It runs 1.0.0.');
    });

    test('being connected is the proof that its Bluetooth is on', () {
      expect(checks(info: null, linked: false).first.ok, true);
    });

    test('a setup code that was not given is a failed check', () {
      final list = checks(codeRequired: true, codeAccepted: false);

      expect(list.map((c) => c.label), contains('Setup code'));
      expect(list.firstWhere((c) => c.label == 'Setup code').ok, false);
      expect(checks(codeRequired: true).firstWhere((c) => c.label == 'Setup code').ok, true);
    });

    test('an SC-1 without the update service says what to do', () {
      final list = checks(info: const Sc1UpdateInfo(supported: false));

      expect(list.last.ok, false);
      expect(list.last.detail, contains('updated the usual way once'));
      expect(checks(linked: false).last.ok, false);
    });

    test('an unknown version and an unknown signal are said plainly', () {
      final list = checks(
        info: const Sc1UpdateInfo(supported: true),
        rssi: null,
      );

      expect(list.last.detail, 'Ready. Its software version is not known.');
      expect(list.first.detail, 'SC1-2063 is connected.');
    });
  });

  group('what the SC-1 says about updating', () {
    test('an SC-1 that offers it', () {
      final info = Sc1UpdateInfo.fromSetupInfo({
        'name': 'SC1-2063',
        'update': {'supported': true, 'version': '1.0.0', 'max_bytes': 1000},
      });

      expect(info.supported, true);
      expect(info.installed, const Sc1Version(1, 0, 0));
      expect(info.fits(1000), true);
      expect(info.fits(1001), false);
    });

    test('an SC-1 without the field cannot be updated over Bluetooth', () {
      expect(Sc1UpdateInfo.fromSetupInfo({'name': 'SC1-2063'}).supported, false);
      expect(Sc1UpdateInfo.fromSetupInfo(null).supported, false);
      expect(
        Sc1UpdateInfo.fromSetupInfo({
          'update': {'supported': false},
        }).supported,
        false,
      );
    });

    test('a state this app does not know is not a crash', () {
      expect(Sc1UpdateState.parse('a_future_state'), Sc1UpdateState.unknown);
      expect(Sc1UpdateState.parse('rolled_back'), Sc1UpdateState.rolledBack);
    });

    test('the status is read from the SC-1\'s JSON', () {
      final status = Sc1UpdateStatus.decode(
        utf8.encode(
          jsonEncode({
            'state': 'receiving',
            'received': 250,
            'size': 1000,
            'version': '1.0.0',
          }),
        ),
      );

      expect(status.state, Sc1UpdateState.receiving);
      expect(status.fraction, 0.25);
      expect(Sc1UpdateStatus(state: Sc1UpdateState.idle).fraction, isNull);
    });
  });

  group('a data frame', () {
    test('starts with the offset, four bytes, big-endian', () {
      final bytes = Uint8List.fromList(List.generate(300, (i) => i % 256));

      final frame = Sc1UpdateProtocol.frame(258, bytes, 270);

      expect(frame.sublist(0, 4), [0, 0, 1, 2]);
      expect(frame.sublist(4), bytes.sublist(258, 270));
    });
  });

  group('sending a package', () {
    test('delivers every byte, in order, and reports the steps', () async {
      final package = packageOf(1500);
      final sc1 = FakeSc1();
      final seen = <Sc1UpdateState>[];

      final outcome = await clientFor(sc1).send(
        package,
        onStatus: (s) => seen.add(s.state),
      );

      expect(outcome.result, Sc1UpdateResult.success);
      expect(outcome.version, const Sc1Version(1, 1, 0));
      expect(sc1.held.takeBytes(), package.bytes);
      expect(sc1.frameOffsets, sc1.frameOffsets.toList()..sort());
      expect(sc1.controlCommands.first, {
        'op': 'begin',
        'size': package.size,
        'sha256': package.sha256,
        'version': '1.1.0',
      });
      expect(
        seen.where((s) => s != Sc1UpdateState.receiving).toList(),
        [
          Sc1UpdateState.verifying,
          Sc1UpdateState.installing,
          Sc1UpdateState.restarting,
          Sc1UpdateState.done,
        ],
      );
    });

    test('never runs further ahead than the window', () async {
      final package = packageOf(4000);
      final sc1 = FakeSc1(maxPayload: 100, ackEvery: 200);

      await clientFor(sc1, window: 500).send(package);

      expect(sc1.peakInFlight, lessThanOrEqualTo(500 + 100));
    });

    test('carries on from what the SC-1 already holds', () async {
      final package = packageOf(2000);
      final sc1 = FakeSc1()..holdAlready(package, 1200);

      final outcome = await clientFor(sc1).send(package);

      expect(outcome.result, Sc1UpdateResult.success);
      expect(sc1.frameOffsets.first, 1200);
      expect(sc1.held.takeBytes(), package.bytes);
    });

    test('sends the lost part again when a frame never arrives', () async {
      final package = packageOf(2000);
      final sc1 = FakeSc1(dropFrameNumbers: {4});

      final outcome = await clientFor(sc1).send(package);

      expect(outcome.result, Sc1UpdateResult.success);
      expect(sc1.held.takeBytes(), package.bytes);
    });

    test('gives up when the SC-1 stops answering', () async {
      final package = packageOf(2000);
      final sc1 = FakeSc1(dropFrameNumbers: {for (var i = 1; i < 500; i++) i});

      expect(
        clientFor(sc1).send(package),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('an SC-1 that refuses at the start gets no data', () async {
      final package = packageOf(1500);
      final sc1 = FakeSc1(refuseBegin: 'version_not_newer');

      final outcome = await clientFor(sc1).send(package);

      expect(outcome.result, Sc1UpdateResult.failed);
      expect(outcome.errorCode, 'version_not_newer');
      expect(sc1.frameOffsets, isEmpty);
    });

    test('says so when the SC-1 rejects the package after receiving it', () async {
      final sc1 = FakeSc1(finish: Sc1UpdateState.failed, finishError: 'bad_signature');

      final outcome = await clientFor(sc1).send(packageOf(1500));

      expect(outcome.result, Sc1UpdateResult.failed);
      expect(outcome.errorCode, 'bad_signature');
    });

    test('says so when the old version had to be put back', () async {
      final sc1 = FakeSc1(
        finish: Sc1UpdateState.rolledBack,
        finishError: 'health_check_failed',
      );

      final outcome = await clientFor(sc1).send(packageOf(1500));

      expect(outcome.result, Sc1UpdateResult.rolledBack);
      expect(outcome.errorCode, 'health_check_failed');
      expect(outcome.version, const Sc1Version(1, 0, 0)); // the old one runs again
    });

    test('does not start while the SC-1 is already installing', () async {
      final sc1 = FakeSc1()..state = Sc1UpdateState.installing;

      final outcome = await clientFor(sc1).send(packageOf(1500));

      expect(outcome.errorCode, 'busy');
      expect(sc1.controlCommands, isEmpty);
    });

    test('stops and tells the SC-1 to drop what it holds when cancelled', () async {
      final package = packageOf(5000);
      final sc1 = FakeSc1(ackEvery: 100);
      final client = clientFor(sc1, window: 200);

      final done = client.send(package, onStatus: (s) {
        if (s.received >= 600) client.cancel();
      });
      final outcome = await done;

      expect(outcome.result, Sc1UpdateResult.cancelled);
      expect(sc1.controlCommands.last, {'op': 'cancel'});
      expect(sc1.held.length, 0);
    });

    test('a link that drops while sending is reported, and the transfer can resume', () async {
      final package = packageOf(3000);
      final first = FakeSc1(loseLinkAtBytes: 1000);

      await expectLater(
        clientFor(first).send(package),
        throwsA(isA<Sc1UpdateLinkLost>()),
      );

      // Reconnected: the SC-1 still holds what it had, and the phone continues from there.
      final second = FakeSc1()..holdAlready(package, first.held.length);
      final outcome = await clientFor(second).send(package);

      expect(outcome.result, Sc1UpdateResult.success);
      expect(second.frameOffsets.first, first.held.length);
      expect(second.held.takeBytes(), package.bytes);
    });
  });

  group('the result after the SC-1 restarts', () {
    test('success, from the result the SC-1 kept', () async {
      final sc1 = FakeSc1()..state = Sc1UpdateState.done;

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 5),
      );

      expect(outcome.result, Sc1UpdateResult.success);
      expect(outcome.version, const Sc1Version(1, 1, 0));
    });

    test('success, when it kept no result but runs the new version', () async {
      final sc1 = FakeSc1(installed: '1.1.0'); // idle, version 1.1.0

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 5),
      );

      expect(outcome.result, Sc1UpdateResult.success);
    });

    test('waits while it is still installing, then reports the failure', () async {
      final sc1 = FakeSc1()..state = Sc1UpdateState.installing;
      Timer(const Duration(milliseconds: 40), () {
        sc1.state = Sc1UpdateState.rolledBack;
      });

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 10),
      );

      expect(outcome.result, Sc1UpdateResult.rolledBack);
    });

    test('an SC-1 that is idle on the old version did not install it', () async {
      final sc1 = FakeSc1(); // idle, still 1.0.0

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 5),
        idleGrace: const Duration(milliseconds: 30),
      );

      expect(outcome.result, Sc1UpdateResult.failed);
      expect(outcome.errorCode, 'not_installed');
    });

    test('a result kept from an update to another version is not the answer', () async {
      final sc1 = FakeSc1(target: '1.0.5')..state = Sc1UpdateState.done;

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 5),
        timeout: const Duration(milliseconds: 40),
      );

      expect(outcome.result, Sc1UpdateResult.failed);
      expect(outcome.errorCode, 'timeout');
    });

    test('gives up after the timeout', () async {
      final sc1 = FakeSc1()..state = Sc1UpdateState.installing;

      final outcome = await Sc1UpdateClient.awaitResult(
        sc1,
        target: const Sc1Version(1, 1, 0),
        poll: const Duration(milliseconds: 5),
        timeout: const Duration(milliseconds: 40),
      );

      expect(outcome.errorCode, 'timeout');
    });
  });

  group('the words the person sees', () {
    test('every code the SC-1 can send has its own plain sentence', () {
      const codes = [
        'bad_signature', 'version_not_newer', 'too_old', 'hash_mismatch',
        'size_mismatch', 'corrupt', 'not_zip', 'too_large', 'unsupported_format',
        'wrong_product', 'busy', 'no_space', 'health_check_failed', 'timeout',
        'not_installed', 'new_code_rejected', 'packages_failed', 'unpack_failed',
        'no_trusted_key', 'install_failed', 'interrupted', 'rollback_failed',
        'controller_not_prepared', 'settings_failed', 'not_authorized',
      ];
      final sentences = {for (final code in codes) Sc1UpdateText.forError(code)};

      expect(sentences, isNot(contains('The update could not be installed.')));
      expect(sentences.length, greaterThan(14));
    });

    test('a code the app does not know still gets a sentence', () {
      expect(Sc1UpdateText.forError('something_new'), 'The update could not be installed.');
      expect(Sc1UpdateText.forError(null), 'The update could not be installed.');
    });
  });
}
