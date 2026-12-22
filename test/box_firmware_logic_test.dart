import 'dart:io';
import 'dart:typed_data';

import 'package:authenticav/services/box_firmware_service.dart';
import 'package:authenticav/services/unit_status_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/box_firmware_fixtures.dart';

const _vendor =
    r'C:\Users\USER.GKB-CORP-00033\Downloads\For_AdiTeam\For_AdiTeam';
final _vendorRx = File('$_vendor\\16MB_AES67\\ast1530-c+aes67\\webfwc.bin');
final _vendorTx = File('$_vendor\\16MB_AES67\\ast1530-h+aes67\\webfwh.bin');
final _vendorPatch = File('$_vendor\\webfw_TXRX_patch_261021-dhcp.bin');

Future<KnownFirmwareList> _appList() async {
  final text = await File('assets/firmware/manifest.json').readAsString();
  return KnownFirmwareList.parse(text);
}

Future<FirmwareFailure> _refused(
  String name,
  Uint8List bytes, [
  KnownFirmwareList? known,
]) async {
  try {
    await FirmwareFileReader.read(name, bytes, known ?? KnownFirmwareList.empty);
  } on FirmwareFailure catch (e) {
    return e;
  }
  fail('$name was accepted');
}

void main() {
  group('version comparison', () {
    int? cmp(String a, String b, {String? ba, String? bb}) =>
        FirmwareVersion.compare(a, ba, b, bb);

    test('compares by number, not by text', () {
      expect(cmp('A9.19.9', 'A9.19.11'), lessThan(0));
      expect(cmp('A9.19.11', 'A9.19.9'), greaterThan(0));
      expect(cmp('A9.19.11', 'A9.19.11'), 0);
      expect(cmp('A9.2.0', 'A9.19.0'), lessThan(0));
      expect(cmp('A10.0.0', 'A9.99.99'), greaterThan(0));
    });

    test('missing segments count as zero, the letter is ignored', () {
      expect(cmp('A9.19', 'A9.19.0'), 0);
      expect(cmp('9.19.9', 'A9.19.11'), lessThan(0));
      expect(cmp('v9.19.11', 'A9.19.11'), 0);
    });

    test('build number breaks a tie only when both are known', () {
      expect(cmp('A9.19.11', 'A9.19.11', ba: '5351', bb: '5353'), lessThan(0));
      expect(cmp('A9.19.11', 'A9.19.11', ba: null, bb: '5353'), 0);
      expect(cmp('A9.19.9', 'A9.19.11', ba: '9999', bb: '1'), lessThan(0));
    });

    test('unreadable versions give no answer', () {
      expect(FirmwareVersion.tryParse(null), isNull);
      expect(FirmwareVersion.tryParse('banana'), isNull);
      expect(FirmwareVersion.compare(null, null, 'A9.1.0', null), isNull);
    });

    test('a typed version is made the way the SC-1 takes it', () {
      expect(FirmwareVersion.normalize(' a9.19.11 '), 'A9.19.11');
      expect(FirmwareVersion.normalize('A9.19.12'), 'A9.19.12');
      expect(FirmwareVersion.normalize('9.19.11'), isNull);
      expect(FirmwareVersion.normalize('A9.19'), isNull);
      expect(FirmwareVersion.normalize('A9.19.11 build 5353'), isNull);
      expect(FirmwareVersion.normalize(null), isNull);
    });
  });

  group('what an update does to a box (same rules as the SC-1)', () {
    BoxPlan plan(
      UnitStatus u, {
      FirmwareFile? firmware,
      FirmwareFile? patch,
      String? target = 'A9.19.11',
    }) => planBox(u, firmware: firmware, patch: patch, target: target);

    final fw = rxFile();
    final p = patchFile();

    test('offline, no file and an unreported version can not be updated', () {
      expect(
        plan(unit('a', reachable: false, version: 'A9.19.9'), firmware: fw)
            .state,
        BoxFirmwareState.offline,
      );
      expect(
        plan(unit('a', version: 'A9.19.9')).state,
        BoxFirmwareState.noFile,
      );
      expect(plan(unit('a'), firmware: fw).state, BoxFirmwareState.unknown);
      for (final s in [
        BoxFirmwareState.offline,
        BoxFirmwareState.noFile,
        BoxFirmwareState.unknown,
      ]) {
        expect(BoxPlan(s).selectable, isFalse);
      }
    });

    test('an older box gets the firmware, then the patch', () {
      final r = plan(unit('a', version: 'A9.19.9'), firmware: fw, patch: p);
      expect(r.state, BoxFirmwareState.needsFirmware);
      expect((r.firmware, r.patch), (true, true));
      expect(r.selectable && r.needsUpdate, isTrue);
    });

    test('the firmware alone on a stock box', () {
      final r = plan(unit('a', version: 'A9.19.9'), firmware: fw);
      expect(r.state, BoxFirmwareState.needsFirmware);
      expect((r.firmware, r.patch), (true, false));
    });

    test('a patched box is not offered the firmware without the patch', () {
      final r = plan(
        unit('a', version: 'A9.19.9', patch: patchName),
        firmware: fw,
      );
      expect(r.state, BoxFirmwareState.blocked);
      expect(r.reason, contains('Choose the patch file too'));
      expect(r.selectable, isFalse);
    });

    test('a box on the version without the patch gets only the patch', () {
      for (final firmware in [fw, null]) {
        final r = plan(
          unit('a', version: 'A9.19.11'),
          firmware: firmware,
          patch: p,
        );
        expect(r.state, BoxFirmwareState.needsPatch);
        expect((r.firmware, r.patch), (false, true));
      }
      // Another patch counts as lacking this one.
      expect(
        plan(
          unit('a', version: 'A9.19.11', patch: 'webfw_old.bin'),
          patch: p,
        ).state,
        BoxFirmwareState.needsPatch,
      );
    });

    test('up to date with what was chosen', () {
      expect(
        plan(unit('a', version: 'A9.19.11'), firmware: fw).state,
        BoxFirmwareState.upToDate,
      );
      expect(
        plan(
          unit('a', version: 'A9.19.11', patch: patchName),
          firmware: fw,
          patch: p,
        ).state,
        BoxFirmwareState.upToDate,
      );
      // The build does not matter: the SC-1 checks the version.
      expect(
        plan(unit('a', version: 'A9.19.11', build: '5351'), firmware: fw)
            .state,
        BoxFirmwareState.upToDate,
      );
    });

    test('the patch alone on an older box needs the firmware too', () {
      final r = plan(unit('a', version: 'A9.19.9'), patch: p);
      expect(r.state, BoxFirmwareState.blocked);
      expect(r.reason, contains('Choose the VRX1 firmware for A9.19.11'));
      // Nothing known to put the patch on: the firmware is needed.
      expect(
        plan(unit('a', version: 'A9.19.11'), patch: p, target: null).state,
        BoxFirmwareState.blocked,
      );
    });

    test('a newer box would go back; it can be picked by hand only', () {
      final r = plan(unit('a', version: 'A9.20.0'), firmware: fw, patch: p);
      expect(r.state, BoxFirmwareState.newer);
      expect((r.firmware, r.patch), (true, true));
      expect(r.selectable, isTrue);
      expect(r.needsUpdate, isFalse);
    });

    test('the firmware chosen decides the version, not the known one', () {
      final r = plan(
        unit('a', version: 'A9.19.11'),
        firmware: rxFile(version: 'A9.19.12', known: false),
        target: 'A9.19.11',
      );
      expect(r.state, BoxFirmwareState.needsFirmware);
    });
  });

  group('selection', () {
    final fw = rxFile();
    BoxPlan plan(UnitStatus u) => planBox(u, firmware: fw, target: 'A9.19.11');
    final units = [
      unit('old', version: 'A9.19.9'),
      unit('cur', version: 'A9.19.11'),
      unit('new', version: 'A9.20.0'),
      unit('off', reachable: false, version: 'A9.19.9'),
      unit('unk'),
    ];

    test('select all that need an update never takes a box back', () {
      final s = FirmwareSelection()..selectNeedingUpdate(units, plan);
      expect(s.ids, {'old'});
    });

    test('select all takes every box that can be updated', () {
      final s = FirmwareSelection()..selectAll(units, plan);
      expect(s.ids, {'old', 'new'});
    });

    test('nothing can be ticked without a file', () {
      final s =
          FirmwareSelection()..selectAll(units, (u) => planBox(u));
      expect(s.count, 0);
    });

    test('prune drops boxes that went offline or no longer fit', () {
      final s =
          FirmwareSelection()
            ..toggle('old', true)
            ..toggle('new', true)
            ..toggle('new', false);
      expect(s.ids, {'old'});
      s.prune([unit('old', reachable: false)], plan);
      expect(s.count, 0);
    });
  });

  group('the list of known files', () {
    test('the list in the app names the vendor files and the patch', () async {
      final known = await _appList();
      expect(known.problem, isNull);
      expect(known.files, hasLength(3));
      expect(known.newestVersion(FirmwareKind.tx), 'A9.19.11');
      expect(known.newestVersion(FirmwareKind.rx), 'A9.19.11');
      final patch = known.files.singleWhere((f) => f.role.name == 'patch');
      expect(patch.patchName, 'webfw_TXRX_patch_261021-dhcp.bin');
      // Only fingerprints: no firmware file ships inside the app.
      final bins = Directory(
        'assets/firmware',
      ).listSync().where((f) => f.path.endsWith('.bin'));
      expect(bins, isEmpty);
    });

    test('bad lists give an empty list with a reason', () async {
      for (final text in ['not json', '[]', '{"packages": 3}']) {
        final k = KnownFirmwareList.parse(text);
        expect(k.files, isEmpty);
        expect(k.problem, isNotNull);
      }
      final none = await KnownFirmwareList.load(FakeAssets(null));
      expect(none.files, isEmpty);
      expect(none.problem, isNotNull);
    });

    test('entries that cannot be used are left out', () {
      final good = knownEntry('tx', txBytes);
      final k = KnownFirmwareList.parse(
        manifestOf([
          good,
          {...good, 'kind': 'zz'},
          {...good, 'version': 'banana'},
          {...good, 'sha256': 'abc'},
          {...good, 'file': ''},
        ]),
      );
      expect(k.files, hasLength(1));
    });

    test('the newest version is picked by number', () {
      final k = KnownFirmwareList.parse(
        manifestOf([
          knownEntry('tx', txBytes, version: 'A9.19.9'),
          knownEntry('tx', rxBytes, version: 'A9.19.11'),
        ]),
      );
      expect(k.newestVersion(FirmwareKind.tx), 'A9.19.11');
      expect(k.newestVersion(FirmwareKind.rx), isNull);
    });
  });

  group('reading a chosen file', () {
    test('a known file takes its version from the list', () async {
      final f = await FirmwareFileReader.read('my-rx.bin', rxBytes, knownList());
      expect(f.known, isTrue);
      expect(f.kind, FirmwareKind.rx);
      expect(f.version, 'A9.19.11');
      expect(f.build, '5353');
      expect(f.name, 'my-rx.bin');
      expect(f.bytes, rxBytes);
      final p = await FirmwareFileReader.read('p.bin', patchBytes, knownList());
      expect(p.isPatch && p.known, isTrue);
      expect(p.patchName, patchName);
    });

    test('an unknown firmware is read: its kind, but no version', () async {
      for (final (kind, want) in [
        ('tx', FirmwareKind.tx),
        ('rx', FirmwareKind.rx),
      ]) {
        final f = await FirmwareFileReader.read(
          'new.bin',
          firmwarePackage(kind, script: 'case x in ast1530-${kind == 'rx' ? 'c' : 'h'}-v?) ;; esac\n'),
          knownList(),
        );
        expect(f.known, isFalse);
        expect(f.kind, want);
        expect(f.version, isNull);
        expect(f.withVersion('A9.19.12').version, 'A9.19.12');
      }
    });

    test('an unknown patch is read: the name its page carries', () async {
      final f = await FirmwareFileReader.read(
        'p2.bin',
        patchPackage(name: 'webfw_TXRX_patch_new.bin'),
        KnownFirmwareList.empty,
      );
      expect(f.isPatch, isTrue);
      expect(f.known, isFalse);
      expect(f.patchName, 'webfw_TXRX_patch_new.bin');
    });

    test('files that are not firmware are refused in plain words', () async {
      expect(
        (await _refused('empty.bin', Uint8List(0))).message,
        'The file is empty.',
      );
      expect(
        (await _refused('photo.jpg', Uint8List.fromList([0xff, 0xd8, 1])))
            .message,
        contains('not a firmware file'),
      );
      expect(
        (await _refused('notes.gz', tarGz({'readme.txt': [65]}))).message,
        contains('not a firmware file'),
      );
      final broken = Uint8List.fromList(rxBytes.sublist(0, rxBytes.length ~/ 2));
      expect(
        (await _refused('cut.bin', broken)).message,
        contains('not a firmware file'),
      );
    });

    test('a firmware that names no kind, or both, is refused', () async {
      for (final script in [
        '#only a comment: ast1530-c-v1\necho hi\n',
        'ast1530-c-v1 ast1530-h-v1\n',
      ]) {
        final e = await _refused('x.bin', firmwarePackage('rx', script: script));
        expect(e.message, contains('which kind of box'));
      }
    });

    test('a patch without a name on its page is refused', () async {
      for (final bytes in [patchPackage(name: null), patchPackage(page: false)]) {
        final e = await _refused('p.bin', bytes);
        expect(e.message, contains('does not carry an Authentic patch name'));
      }
      final e = await _refused(
        'p.bin',
        patchPackage(name: '__AUTHENTIC_PATCH__'),
      );
      expect(e.message, contains('does not carry'));
    });

    test('a file over the limit is refused before it is read', () async {
      final e = await _refused(
        'huge.bin',
        Uint8List(FirmwareFileReader.maxBytes + 1),
      );
      expect(e.message, contains('largest a box takes is 40 MB'));
    });
  });

  group('the real vendor files', () {
    final skip =
        !_vendorRx.existsSync() ||
                !_vendorTx.existsSync() ||
                !_vendorPatch.existsSync()
            ? 'vendor files not on this PC'
            : null;

    test('are known by the app, each in its place', () async {
      final known = await _appList();
      final rx = await FirmwareFileReader.read(
        'webfwc.bin',
        await _vendorRx.readAsBytes(),
        known,
      );
      expect((rx.known, rx.kind, rx.version), (true, FirmwareKind.rx, 'A9.19.11'));
      final tx = await FirmwareFileReader.read(
        'webfwh.bin',
        await _vendorTx.readAsBytes(),
        known,
      );
      expect((tx.known, tx.kind, tx.version), (true, FirmwareKind.tx, 'A9.19.11'));
      final p = await FirmwareFileReader.read(
        'patch.bin',
        await _vendorPatch.readAsBytes(),
        known,
      );
      expect((p.known, p.patchName), (true, 'webfw_TXRX_patch_261021-dhcp.bin'));
    }, skip: skip);

    test('are read correctly even without the list', () async {
      final rx = FirmwareFileReader.inspect(await _vendorRx.readAsBytes());
      expect((rx.problem, rx.kind), (null, FirmwareKind.rx));
      final tx = FirmwareFileReader.inspect(await _vendorTx.readAsBytes());
      expect((tx.problem, tx.kind), (null, FirmwareKind.tx));
      final p = FirmwareFileReader.inspect(await _vendorPatch.readAsBytes());
      expect(
        (p.problem, p.role, p.patchName),
        (null, FirmwareFileRole.patch, 'webfw_TXRX_patch_261021-dhcp.bin'),
      );
    }, skip: skip);
  });

  group('jobs', () {
    test('parses the answer, with the patch step', () {
      final j = FwJob.parse('''
      {"job_id":"j1","kind":"rx","expected_version":"A9.19.11",
       "expected_patch":"webfw_TXRX_patch_261021-dhcp.bin","state":"running",
       "devices":[{"device_id":"d1","ip":"10.0.0.5","name":"Lobby","state":"flashing",
                   "step":"patch","version_before":"A9.19.9","version_after":"A9.19.11",
                   "patch_before":null,"patch_after":null},
                  {"device_id":"d2","ip":"10.0.0.6","name":"","state":"failed",
                   "message":"No answer after restart"}]}''');
      expect(j.jobId, 'j1');
      expect(j.kind, FirmwareKind.rx);
      expect(j.expectedPatch, 'webfw_TXRX_patch_261021-dhcp.bin');
      expect(j.isRunning, isTrue);
      expect(j.devices[0].step, 'patch');
      expect(j.devices[0].stateLabel, 'Installing the patch');
      expect(j.devices[1].displayName, '10.0.0.6');
      expect(j.failedCount, 1);
    });

    test('an older SC-1 answer without the patch fields still reads', () {
      final j = FwJob.parse(
        '{"job_id":"j","kind":"tx","expected_version":"A9.19.11",'
        '"devices":[{"device_id":"d","ip":"1.1.1.1","name":"a","state":"queued"}]}',
      );
      expect(j.isRunning, isTrue);
      expect(j.expectedPatch, isNull);
      expect(j.devices.single.stateLabel, 'Waiting');
    });

    test('an unknown job state stops once every box has finished', () {
      final running = FwJob.parse(
        '{"job_id":"j","state":"weird","devices":[{"device_id":"d","state":"queued"}]}',
      );
      final finished = FwJob.parse(
        '{"job_id":"j","state":"weird","devices":[{"device_id":"d","state":"done"}]}',
      );
      expect(running.isRunning, isTrue);
      expect(finished.isRunning, isFalse);
    });

    test('a job without an id is refused', () {
      expect(() => FwJob.parse('{"state":"running"}'), throwsFormatException);
      expect(() => FwJob.parse('[]'), throwsFormatException);
    });

    test('every box state has plain words, with the step while busy', () {
      expect(FwDeviceState.parse('queued').label, 'Waiting');
      expect(FwDeviceState.parse('done').label, 'Done');
      expect(FwDeviceState.parse('skipped').label, 'Not started');
      String label(String state, String? step) =>
          jobDevice('d', FwDeviceState.parse(state), step: step).stateLabel;
      expect(label('uploading', 'firmware'), 'Uploading the firmware');
      expect(label('flashing', 'firmware'), 'Installing the firmware');
      expect(label('rebooting', 'patch'), 'Restarting after the patch');
      expect(label('verifying', 'patch'), 'Checking the patch');
      expect(label('flashing', null), 'Installing');
      expect(label('done', 'patch'), 'Done');
    });
  });
}
