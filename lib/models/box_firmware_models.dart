import 'dart:convert';
import 'dart:typed_data';

import '../services/unit_status_service.dart' show UnitStatus;

/// The two kinds of box. Tx = VTX1 (source), Rx = VRX1 (screen).
enum FirmwareKind {
  tx('tx', 'VTX1'),
  rx('rx', 'VRX1');

  /// What the controller calls it on the wire.
  final String wire;

  /// The product name the installer knows.
  final String product;
  const FirmwareKind(this.wire, this.product);

  static FirmwareKind? parse(Object? value) {
    final text = value?.toString().trim().toLowerCase();
    for (final kind in values) {
      if (kind.wire == text) return kind;
    }
    return null;
  }
}

/// A firmware version such as "A9.19.11", compared by its numbers
/// (9.19.9 comes before 9.19.11). A leading letter is ignored.
class FirmwareVersion implements Comparable<FirmwareVersion> {
  final List<int> parts;
  final String text;
  const FirmwareVersion._(this.parts, this.text);

  static final RegExp _pattern = RegExp(
    r'^\s*[A-Za-z]*\s*v?(\d+(?:\.\d+)*)\s*$',
    caseSensitive: false,
  );

  /// What the SC-1 accepts as the version boxes must run afterwards.
  static final RegExp sc1Pattern = RegExp(r'^[A-Z]\d+\.\d+\.\d+$');

  static FirmwareVersion? tryParse(String? raw) {
    if (raw == null) return null;
    final match = _pattern.firstMatch(raw);
    if (match == null) return null;
    final parts = match.group(1)!.split('.').map(int.parse).toList();
    return FirmwareVersion._(parts, raw.trim());
  }

  /// "a9.19.11 " -> "A9.19.11"; null when it is not a version the SC-1 takes.
  static String? normalize(String? raw) {
    final text = raw?.trim().toUpperCase() ?? '';
    return sc1Pattern.hasMatch(text) ? text : null;
  }

  @override
  int compareTo(FirmwareVersion other) {
    final length =
        parts.length > other.parts.length ? parts.length : other.parts.length;
    for (var i = 0; i < length; i++) {
      final a = i < parts.length ? parts[i] : 0;
      final b = i < other.parts.length ? other.parts[i] : 0;
      if (a != b) return a < b ? -1 : 1;
    }
    return 0;
  }

  /// Compares two versions, the build number breaking a tie when both are
  /// known. Negative: [versionA] is older. Null when a version can't be read.
  static int? compare(
    String? versionA,
    String? buildA,
    String? versionB,
    String? buildB,
  ) {
    final a = tryParse(versionA);
    final b = tryParse(versionB);
    if (a == null || b == null) return null;
    final byVersion = a.compareTo(b);
    if (byVersion != 0) return byVersion;
    final x = int.tryParse(buildA?.trim() ?? '');
    final y = int.tryParse(buildB?.trim() ?? '');
    if (x == null || y == null) return 0;
    return x.compareTo(y);
  }
}

/// What a firmware file does to a box.
enum FirmwareFileRole {
  /// The ASPEED firmware for one kind of box (webfwh.bin / webfwc.bin). It
  /// turns a box into a plain ASPEED box, removing the Authentic patch.
  firmware,

  /// The Authentic patch: one file for Tx and Rx, installed after the
  /// firmware. Authentic logo, faster DHCP fall back, its own web page.
  patch,
}

/// A firmware file the app knows by its fingerprint, from
/// assets/firmware/manifest.json. The files themselves are not in the app:
/// the installer chooses them on the phone.
class KnownFirmware {
  final FirmwareFileRole role;

  /// Firmware only.
  final FirmwareKind? kind;
  final String? version;
  final String? build;

  /// Patch only: the name a box shows once it has the patch.
  final String? patchName;

  /// The file's usual name, for help texts.
  final String file;
  final String sha256;
  final int? size;

  const KnownFirmware({
    required this.role,
    required this.file,
    required this.sha256,
    this.kind,
    this.version,
    this.build,
    this.patchName,
    this.size,
  });
}

/// A file the installer chose on the phone, after the app has read it.
class FirmwareFile {
  /// The name it has on the phone.
  final String name;
  final Uint8List bytes;
  final String sha256;
  final FirmwareFileRole role;

  /// Firmware only: the kind of box it is for.
  final FirmwareKind? kind;

  /// Firmware only: the version boxes run afterwards. For a file the app
  /// does not know, the installer types it in.
  final String? version;
  final String? build;

  /// Patch only: the name a box shows once it has the patch.
  final String? patchName;

  /// In the app's list of known files (so its version is certain).
  final bool known;

  const FirmwareFile({
    required this.name,
    required this.bytes,
    required this.sha256,
    required this.role,
    required this.known,
    this.kind,
    this.version,
    this.build,
    this.patchName,
  });

  bool get isPatch => role == FirmwareFileRole.patch;

  FirmwareFile withVersion(String version) => FirmwareFile(
    name: name,
    bytes: bytes,
    sha256: sha256,
    role: role,
    known: known,
    kind: kind,
    version: version,
    build: build,
    patchName: patchName,
  );

  /// "A9.19.11 (build 5353)".
  String get versionLabel {
    final v = version ?? 'unknown version';
    return build == null ? v : '$v (build $build)';
  }

  /// What it is, in plain words.
  String get description =>
      isPatch ? 'Authentic patch' : '${kind!.product} firmware $versionLabel';
}

/// Where a box stands against the chosen files.
enum BoxFirmwareState {
  /// Doesn't answer: can't be updated now.
  offline,

  /// No file chosen that applies to this kind of box.
  noFile,

  /// Answers, but didn't report its version.
  unknown,
  upToDate,

  /// Runs an older version than the chosen firmware.
  needsFirmware,

  /// Runs a newer version: the chosen firmware would take it back.
  newer,

  /// Runs the right version but lacks the chosen patch.
  needsPatch,

  /// Needs a file that was not chosen; [BoxPlan.reason] says which.
  blocked,
}

/// What an update with the chosen files would do to one box. Follows the
/// SC-1's own rules, so a box the app offers is not refused by the SC-1.
class BoxPlan {
  final BoxFirmwareState state;

  /// The box would get the firmware, then (when [patch]) the patch.
  final bool firmware;
  final bool patch;

  /// Why the box can't be updated with the chosen files ([BoxFirmwareState.blocked]).
  final String? reason;

  const BoxPlan(
    this.state, {
    this.firmware = false,
    this.patch = false,
    this.reason,
  });

  bool get selectable =>
      state == BoxFirmwareState.needsFirmware ||
      state == BoxFirmwareState.newer ||
      state == BoxFirmwareState.needsPatch;

  /// Behind the chosen files (a newer box is not "behind").
  bool get needsUpdate =>
      state == BoxFirmwareState.needsFirmware ||
      state == BoxFirmwareState.needsPatch;
}

/// What an update would do to [unit]. [firmware] is the chosen firmware for
/// the unit's kind, [patch] the chosen patch, [target] the version the box
/// must run afterwards: the firmware's, or with the patch alone the version
/// the patch goes on.
BoxPlan planBox(
  UnitStatus unit, {
  FirmwareFile? firmware,
  FirmwareFile? patch,
  String? target,
}) {
  final product = unit.isTx ? FirmwareKind.tx.product : FirmwareKind.rx.product;
  if (!unit.reachable) return const BoxPlan(BoxFirmwareState.offline);
  if (firmware == null && patch == null) {
    return const BoxPlan(BoxFirmwareState.noFile);
  }
  final version = unit.firmwareVersion;
  if (version == null) return const BoxPlan(BoxFirmwareState.unknown);
  final goal = firmware?.version ?? target;
  if (goal == null) {
    return BoxPlan(
      BoxFirmwareState.blocked,
      reason: 'Choose the $product firmware file too.',
    );
  }
  final order = FirmwareVersion.compare(version, null, goal, null);
  if (order == null) return const BoxPlan(BoxFirmwareState.unknown);
  final needsFirmware = order != 0;
  if (needsFirmware && firmware == null) {
    return BoxPlan(
      BoxFirmwareState.blocked,
      reason:
          'Runs $version. Choose the $product firmware for $goal too; the '
          'patch goes on $goal.',
    );
  }
  final hasPatch = unit.authenticPatch;
  if (needsFirmware && patch == null && hasPatch != null) {
    return const BoxPlan(
      BoxFirmwareState.blocked,
      reason:
          'Has the Authentic patch. Choose the patch file too: the firmware '
          'removes it.',
    );
  }
  final needsPatch =
      patch != null && (needsFirmware || hasPatch != patch.patchName);
  if (!needsFirmware && !needsPatch) {
    return const BoxPlan(BoxFirmwareState.upToDate);
  }
  if (!needsFirmware) {
    return const BoxPlan(BoxFirmwareState.needsPatch, patch: true);
  }
  return BoxPlan(
    order > 0 ? BoxFirmwareState.newer : BoxFirmwareState.needsFirmware,
    firmware: true,
    patch: needsPatch,
  );
}

/// Which boxes of one kind are ticked. Only boxes that can be updated with
/// the chosen files can be ticked.
class FirmwareSelection {
  final Set<String> _ids = {};

  Set<String> get ids => Set.unmodifiable(_ids);
  int get count => _ids.length;
  bool contains(String id) => _ids.contains(id);

  void toggle(String id, bool selected) {
    if (selected) {
      _ids.add(id);
    } else {
      _ids.remove(id);
    }
  }

  /// Every box that can be updated.
  void selectAll(List<UnitStatus> units, BoxPlan Function(UnitStatus) plan) {
    _ids
      ..clear()
      ..addAll([
        for (final u in units)
          if (plan(u).selectable) u.id,
      ]);
  }

  /// Every box behind the chosen files (never one that would go back).
  void selectNeedingUpdate(
    List<UnitStatus> units,
    BoxPlan Function(UnitStatus) plan,
  ) {
    _ids
      ..clear()
      ..addAll([
        for (final u in units)
          if (plan(u).needsUpdate) u.id,
      ]);
  }

  void clear() => _ids.clear();

  /// Drops boxes that went offline, disappeared, or no longer fit the files.
  void prune(List<UnitStatus> units, BoxPlan Function(UnitStatus) plan) {
    final allowed = {
      for (final u in units)
        if (plan(u).selectable) u.id,
    };
    _ids.removeWhere((id) => !allowed.contains(id));
  }
}

enum FwDeviceState {
  queued,
  uploading,
  flashing,
  rebooting,
  verifying,
  done,
  failed,
  skipped,
  unknown;

  static FwDeviceState parse(Object? value) {
    final text = value?.toString().trim().toLowerCase();
    for (final s in values) {
      if (s.name == text) return s;
    }
    return FwDeviceState.unknown;
  }

  bool get finished => this == done || this == failed || this == skipped;
  bool get active =>
      this == uploading ||
      this == flashing ||
      this == rebooting ||
      this == verifying;

  /// Plain words for the installer.
  String get label => switch (this) {
    queued => 'Waiting',
    uploading => 'Uploading',
    flashing => 'Installing',
    rebooting => 'Restarting',
    verifying => 'Checking',
    done => 'Done',
    failed => 'Failed',
    skipped => 'Not started',
    unknown => 'Working',
  };
}

enum FwJobState {
  running,
  done,
  failed,
  cancelled,
  unknown;

  static FwJobState parse(Object? value) {
    final text = value?.toString().trim().toLowerCase();
    for (final s in values) {
      if (s.name == text) return s;
    }
    if (text == 'canceled') return FwJobState.cancelled;
    return FwJobState.unknown;
  }
}

class FwJobDevice {
  final String deviceId;
  final String ip;
  final String name;
  final FwDeviceState state;
  final String? message;

  /// What is being installed now: "firmware" or "patch".
  final String? step;
  final String? versionBefore;
  final String? versionAfter;
  final String? patchBefore;
  final String? patchAfter;

  const FwJobDevice({
    required this.deviceId,
    required this.ip,
    required this.name,
    required this.state,
    this.message,
    this.step,
    this.versionBefore,
    this.versionAfter,
    this.patchBefore,
    this.patchAfter,
  });

  factory FwJobDevice.fromJson(Map json) {
    String? text(String key) {
      final v = json[key]?.toString().trim();
      return v == null || v.isEmpty ? null : v;
    }

    return FwJobDevice(
      deviceId: text('device_id') ?? text('id') ?? '',
      ip: text('ip') ?? '',
      name: text('name') ?? '',
      state: FwDeviceState.parse(json['state']),
      message: text('message'),
      step: text('step'),
      versionBefore: text('version_before'),
      versionAfter: text('version_after'),
      patchBefore: text('patch_before'),
      patchAfter: text('patch_after'),
    );
  }

  /// The name if known, otherwise the address.
  String get displayName => name.isNotEmpty ? name : ip;

  /// The state, with what is being installed while the box is busy:
  /// "Installing the patch".
  String get stateLabel {
    if (!state.active || step == null) return state.label;
    final what = step == 'patch' ? 'the patch' : 'the firmware';
    return switch (state) {
      FwDeviceState.uploading => 'Uploading $what',
      FwDeviceState.flashing => 'Installing $what',
      FwDeviceState.rebooting => 'Restarting after $what',
      FwDeviceState.verifying => 'Checking $what',
      _ => state.label,
    };
  }
}

class FwJob {
  final String jobId;
  final FirmwareKind? kind;
  final String expectedVersion;

  /// The patch each box must show afterwards; null when none was sent.
  final String? expectedPatch;
  final FwJobState state;
  final List<FwJobDevice> devices;

  const FwJob({
    required this.jobId,
    required this.kind,
    required this.expectedVersion,
    required this.state,
    required this.devices,
    this.expectedPatch,
  });

  /// Still going. A state we don't know counts as going while any box is
  /// unfinished, so the screen keeps asking instead of stopping early.
  bool get isRunning =>
      state == FwJobState.running ||
      (state == FwJobState.unknown && devices.any((d) => !d.state.finished));

  int get failedCount =>
      devices.where((d) => d.state == FwDeviceState.failed).length;
  int get doneCount =>
      devices.where((d) => d.state == FwDeviceState.done).length;

  factory FwJob.fromJson(Map json) {
    final id = json['job_id']?.toString().trim() ?? '';
    if (id.isEmpty) {
      throw const FormatException('job without an id');
    }
    final devices = json['devices'];
    final patch = json['expected_patch']?.toString().trim();
    return FwJob(
      jobId: id,
      kind: FirmwareKind.parse(json['kind']),
      expectedVersion: json['expected_version']?.toString().trim() ?? '',
      expectedPatch: patch == null || patch.isEmpty ? null : patch,
      state: FwJobState.parse(json['state'] ?? 'running'),
      devices: [
        if (devices is List)
          for (final d in devices)
            if (d is Map) FwJobDevice.fromJson(d),
      ],
    );
  }

  static FwJob parse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) throw const FormatException('not an object');
    return FwJob.fromJson(decoded);
  }
}

enum FirmwareFailureKind {
  /// The SC-1 can't be reached.
  unreachable,

  /// The SC-1's software has no firmware update feature.
  unsupported,

  /// Another update is already running (409).
  busy,

  /// The SC-1 refused the request and gave reasons (422).
  rejected,
  timedOut,

  /// A chosen file can't be used.
  fileProblem,

  /// The job is unknown to the SC-1.
  notFound,
  other,
}

/// Something went wrong; [message] is plain English for the installer and
/// [reasons] are the SC-1's own reasons, one per line.
class FirmwareFailure implements Exception {
  final FirmwareFailureKind kind;
  final String message;
  final List<String> reasons;
  final int? statusCode;

  const FirmwareFailure(
    this.kind,
    this.message, {
    this.reasons = const [],
    this.statusCode,
  });

  @override
  String toString() => message;
}
