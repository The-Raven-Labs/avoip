import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:authenticav/screens/box_firmware_screen.dart';
import 'package:authenticav/services/box_firmware_service.dart';
import 'package:authenticav/services/unit_status_service.dart';
import 'package:crypto/crypto.dart' as crypto;

String sha256Of(List<int> bytes) => crypto.sha256.convert(bytes).toString();

const patchName = 'webfw_TXRX_patch_test.bin';

UnitStatus unit(
  String id, {
  bool tx = false,
  bool reachable = true,
  String? version,
  String? build,
  String? ip,
  String? patch,
}) => UnitStatus(
  id: id,
  ip: ip ?? '192.168.1.${id.hashCode.abs() % 200 + 10}',
  deviceType: tx ? 'tx' : 'rx',
  reachable: reachable,
  firmwareVersion: version,
  firmwareBuild: build,
  authenticPatch: patch,
);

// ── webfw packages built in memory, like the vendor's ─────────────────────────

Uint8List tarGz(Map<String, List<int>> files, {String prefix = './'}) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.add(ArchiveFile('$prefix${e.key}', e.value.length, e.value));
  }
  return GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive));
}

/// A full firmware package for [kind] ("tx" / "rx").
Uint8List firmwarePackage(String kind, {String? script, bool rootfs = true}) {
  final pattern = kind == 'rx' ? 'ast1530-c-v?' : 'ast1530-h-v?';
  final text =
      script ??
      "#New firmware uses '$pattern'.\ncase \"\$AST_PLATFORM\" in\n"
          '\t$pattern)\n\t\t;;\nesac\n';
  return tarGz({
    'flash.sh': utf8.encode(text),
    'flags.sh': utf8.encode('x=1\n'),
    'mtdblkboot': List.filled(50, 1),
    'mtdblkkernel': List.filled(100, 2),
    if (rootfs) 'mtdblkrootfs': List.filled(100, 3),
    'mtdblkrootfsp': List.filled(10, 4),
  });
}

/// The Authentic patch: its web page names it.
Uint8List patchPackage({String? name = patchName, bool page = true}) {
  final html =
      name == null
          ? '<html>stock</html>'
          : '<html><script>\nvar AUTHENTIC_PATCH = "$name";\n</script></html>';
  return tarGz({
    'flash.sh': utf8.encode('#!/bin/sh\necho patch\n'),
    'flags.sh': utf8.encode('x=1\n'),
    'mtdblklogo': List.filled(20, 5),
    'mtdblkrootfsp': tarGz(
      page ? {'www/index.html': utf8.encode(html)} : {'www/x': [1]},
      prefix: '',
    ),
  });
}

// ── Known files ───────────────────────────────────────────────────────────────

final txBytes = firmwarePackage('tx');
final rxBytes = firmwarePackage('rx');
final patchBytes = patchPackage();

Map<String, Object?> knownEntry(
  String kind,
  Uint8List bytes, {
  String? version = 'A9.19.11',
  String? build = '5353',
  String? file,
  String? patch,
}) => {
  'kind': kind,
  if (version != null && kind != 'patch') 'version': version,
  if (build != null && kind != 'patch') 'build': build,
  'file': file ?? '$kind.bin',
  if (patch != null) 'patch': patch,
  'sha256': sha256Of(bytes),
  'size': bytes.length,
};

String manifestOf(List<Map<String, Object?>> packages) =>
    jsonEncode({'packages': packages});

/// The app's list: Tx and Rx A9.19.11 and the test patch.
KnownFirmwareList knownList() => KnownFirmwareList.parse(
  manifestOf([
    knownEntry('tx', txBytes, file: 'webfwh.bin'),
    knownEntry('rx', rxBytes, file: 'webfwc.bin'),
    knownEntry('patch', patchBytes, file: patchName, patch: patchName),
  ]),
);

class FakeAssets implements FirmwareAssets {
  final String? manifestText;
  FakeAssets(this.manifestText);

  @override
  Future<String?> manifest() async => manifestText;
}

/// Chosen files, as the reader gives them back.
FirmwareFile txFile({String version = 'A9.19.11', bool known = true}) =>
    FirmwareFile(
      name: 'webfwh.bin',
      bytes: txBytes,
      sha256: sha256Of(txBytes),
      role: FirmwareFileRole.firmware,
      known: known,
      kind: FirmwareKind.tx,
      version: version,
      build: known ? '5353' : null,
    );

FirmwareFile rxFile({String version = 'A9.19.11', bool known = true}) =>
    FirmwareFile(
      name: 'webfwc.bin',
      bytes: rxBytes,
      sha256: sha256Of(rxBytes),
      role: FirmwareFileRole.firmware,
      known: known,
      kind: FirmwareKind.rx,
      version: version,
      build: known ? '5353' : null,
    );

FirmwareFile patchFile({bool known = true}) => FirmwareFile(
  name: patchName,
  bytes: patchBytes,
  sha256: sha256Of(patchBytes),
  role: FirmwareFileRole.patch,
  known: known,
  patchName: patchName,
);

// ── Jobs ──────────────────────────────────────────────────────────────────────

FwJobDevice jobDevice(
  String id,
  FwDeviceState state, {
  String? name,
  String? message,
  String? before,
  String? after,
  String? step,
}) => FwJobDevice(
  deviceId: id,
  ip: '10.0.0.${id.length}',
  name: name ?? '',
  state: state,
  message: message,
  step: step,
  versionBefore: before,
  versionAfter: after,
);

FwJob job(
  FwJobState state,
  List<FwJobDevice> devices, {
  FirmwareKind kind = FirmwareKind.tx,
  String id = 'job-1',
  String version = 'A9.19.11',
  String? patch,
}) => FwJob(
  jobId: id,
  kind: kind,
  expectedVersion: version,
  expectedPatch: patch,
  state: state,
  devices: devices,
);

/// What the screen asked the SC-1 to start.
class Started {
  final FirmwareKind kind;
  final String expectedVersion;
  final List<String> deviceIds;
  final FirmwareFile? firmware;
  final FirmwareFile? patch;
  const Started(
    this.kind,
    this.expectedVersion,
    this.deviceIds,
    this.firmware,
    this.patch,
  );
}

/// A controller firmware API the test drives by hand.
class FakeFwService implements BoxFirmwareService {
  FwJob? currentJob;
  Object? currentError;
  final List<FwJob> jobs = [];
  Object? startError;
  Object? jobError;
  FwJob? startResult;
  int cancels = 0;
  int jobCalls = 0;
  final List<Started> started = [];
  Completer<void>? startGate;

  @override
  Future<FwJob?> current() async {
    if (currentError != null) throw currentError!;
    return currentJob;
  }

  @override
  Future<FwJob> job(String jobId) async {
    jobCalls++;
    if (jobError != null) throw jobError!;
    if (jobs.length > 1) return jobs.removeAt(0);
    return jobs.first;
  }

  @override
  Future<FwJob> start({
    required FirmwareKind kind,
    required String expectedVersion,
    required List<String> deviceIds,
    FirmwareFile? firmware,
    FirmwareFile? patch,
  }) async {
    started.add(Started(kind, expectedVersion, deviceIds, firmware, patch));
    if (startGate != null) await startGate!.future;
    if (startError != null) throw startError!;
    return startResult!;
  }

  @override
  Future<void> cancel(String jobId) async => cancels++;
}

/// Files the fake phone hands out when "Choose files" is tapped.
class FakePhoneFiles {
  List<PickedFile> next = const [];
  Object? error;
  int opened = 0;

  Future<List<PickedFile>> pick() async {
    opened++;
    if (error != null) throw error!;
    return next;
  }
}
