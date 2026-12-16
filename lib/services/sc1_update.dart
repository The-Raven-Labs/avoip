import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'sc1_ble_setup.dart';

// Sends a software update to an SC-1 over Bluetooth. No internet, no Wi-Fi, no cloud.
//
// The update is one ZIP, built and signed by Authentic AV (the controller repo's
// deploy/make_firmware.py). The SC-1 checks the signature, backs up what it runs, installs,
// restarts and checks itself, and puts the old version back if the new one does not start.
// The app only carries the file: it never decides whether the file is good.
//
// Protocol. It extends the SC-1's Bluetooth setup service (contract 1.0). The contract
// version is NOT changed: an app that cannot update still sets up Wi-Fi as before.
//
//   Info (read, existing)  gains  "update": {"supported": true, "version": "1.0.0", "max_bytes": N}
//
//   Control  4a7f0010  write      {"op": "begin", "size": N, "sha256": hex, "version": "1.1.0"}
//                                 {"op": "cancel"}
//   Data     4a7f0011  write w/o  [4 bytes big-endian offset][package bytes from that offset]
//   Status   4a7f0012  read+notify
//                                 {"state", "received", "size", "version", "target", "error", "detail"}
//
//   state: idle | receiving | verifying | installing | restarting | done | failed | rolled_back
//
//   begin     "receiving" with "received" = bytes the SC-1 already holds of this very package
//             (same sha256), 0 otherwise: the phone continues from there. A refusal ("failed" +
//             "error") comes back before any data is sent.
//   data      The SC-1 accepts a frame only at offset == received; anything else is ignored. It
//             notifies "received" every few KB, which is also the phone's flow control.
//   received == size   the SC-1 verifies, installs and restarts on its own: verifying, installing,
//             restarting, then done (version = the new one), or rolled_back (the old version runs
//             again, "error" says why), or failed (nothing was installed).
//   The phone loses the link while the SC-1 restarts. It reconnects and reads Status: the result
//   is kept across the restart.

/// A MAJOR.MINOR.PATCH version, as in the package manifest and the SC-1's VERSION file.
class Sc1Version implements Comparable<Sc1Version> {
  final int major, minor, patch;
  const Sc1Version(this.major, this.minor, this.patch);

  static final _pattern = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$');

  static Sc1Version? tryParse(Object? text) {
    final match = text is String ? _pattern.firstMatch(text) : null;
    if (match == null) return null;
    return Sc1Version(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }

  @override
  int compareTo(Sc1Version other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >(Sc1Version other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is Sc1Version && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

class Sc1UpdateFormatException implements Exception {
  final String message;
  const Sc1UpdateFormatException(this.message);
  @override
  String toString() => message;
}

/// What an update ZIP says about itself, read from its manifest. The signature is NOT
/// checked here: the SC-1 does that, and refuses a file that Authentic AV did not sign.
class Sc1UpdatePackage {
  final Uint8List bytes;
  final Sc1Version version;
  final Sc1Version minVersion;
  final String commit;
  final String notes;
  final String sha256;

  Sc1UpdatePackage._(
    this.bytes,
    this.version,
    this.minVersion,
    this.commit,
    this.notes,
    this.sha256,
  );

  int get size => bytes.length;

  /// The largest package an SC-1 takes (its MAX_PACKAGE_BYTES).
  static const maxBytes = 32 * 1024 * 1024;

  factory Sc1UpdatePackage.parse(Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw const Sc1UpdateFormatException(
        'This file is too large for an SC-1 update.',
      );
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const Sc1UpdateFormatException('This file is not a ZIP package.');
    }
    final manifestFile = archive.findFile('manifest.json');
    if (manifestFile == null) {
      throw const Sc1UpdateFormatException('The package has no manifest.');
    }
    final Object? manifest;
    try {
      manifest = jsonDecode(utf8.decode(manifestFile.content));
    } catch (_) {
      throw const Sc1UpdateFormatException(
        'The package manifest is unreadable.',
      );
    }
    if (manifest is! Map ||
        manifest['format'] != 1 ||
        manifest['product'] != 'authenticav-controller') {
      throw const Sc1UpdateFormatException(
        'This is not an SC-1 software update.',
      );
    }
    final version = Sc1Version.tryParse(manifest['version']);
    final minVersion = Sc1Version.tryParse(manifest['min_version'] ?? '0.0.0');
    final files = manifest['files'];
    if (version == null ||
        minVersion == null ||
        files is! Map ||
        !files.containsKey('controller.tar.gz')) {
      throw const Sc1UpdateFormatException(
        'The package manifest is incomplete.',
      );
    }
    return Sc1UpdatePackage._(
      bytes,
      version,
      minVersion,
      manifest['commit'] is String ? manifest['commit'] as String : '',
      manifest['notes'] is String ? manifest['notes'] as String : '',
      crypto.sha256.convert(bytes).toString(),
    );
  }
}

/// What the SC-1 says about updating, from the "update" field of its setup Info.
class Sc1UpdateInfo {
  final bool supported;
  final Sc1Version? installed;
  final int maxBytes;
  const Sc1UpdateInfo({
    required this.supported,
    this.installed,
    this.maxBytes = 0,
  });

  /// A unit without the field (older software) cannot receive an update over Bluetooth.
  factory Sc1UpdateInfo.fromSetupInfo(Map<String, dynamic>? info) {
    final update = info?['update'];
    if (update is! Map || update['supported'] != true) {
      return const Sc1UpdateInfo(supported: false);
    }
    return Sc1UpdateInfo(
      supported: true,
      installed: Sc1Version.tryParse(update['version']),
      maxBytes: update['max_bytes'] is int ? update['max_bytes'] as int : 0,
    );
  }

  bool fits(int packageBytes) => maxBytes == 0 || packageBytes <= maxBytes;
}

/// What can be done with this package on this SC-1, from what the SC-1 says it runs. The same
/// question will be asked of a version the cloud offers, so it is kept apart from the screen.
enum Sc1UpdateAdvice {
  canUpdate,

  /// The SC-1 already runs exactly this version.
  upToDate,

  /// The SC-1 runs a newer version than this package.
  newerOnUnit,

  /// The SC-1 is older than the package's min_version: an earlier update has to come first.
  needsEarlierUpdate,
  tooLarge,

  /// The SC-1 has no update support (no receiver, or no trusted key): it needs a normal deploy once.
  unsupported,
  noPackage,
}

Sc1UpdateAdvice adviseSc1Update({
  required Sc1UpdateInfo? info,
  required bool linked,
  required Sc1UpdatePackage? package,
}) {
  if (info == null || !info.supported || !linked) {
    return Sc1UpdateAdvice.unsupported;
  }
  if (package == null) return Sc1UpdateAdvice.noPackage;
  final installed = info.installed;
  if (installed != null) {
    if (installed == package.version) return Sc1UpdateAdvice.upToDate;
    if (installed > package.version) return Sc1UpdateAdvice.newerOnUnit;
    if (installed.compareTo(package.minVersion) < 0) {
      return Sc1UpdateAdvice.needsEarlierUpdate;
    }
  }
  if (!info.fits(package.size)) return Sc1UpdateAdvice.tooLarge;
  return Sc1UpdateAdvice.canUpdate;
}

/// One line of "is this SC-1 ready for an update?".
class Sc1Check {
  final String label;
  final bool ok;
  final String detail;
  const Sc1Check(this.label, this.ok, this.detail);
}

/// What the phone can tell about a connected SC-1. The Bluetooth line is always a pass: an SC-1
/// whose Bluetooth is off or whose setup service is not running is not found by the scan and
/// cannot be connected to, so being connected is the proof that its Bluetooth is on.
List<Sc1Check> sc1ReadinessChecks({
  required String? name,
  required int? rssi,
  required Sc1UpdateInfo? info,
  required bool updateLinkOpen,
  required bool codeRequired,
  required bool codeAccepted,
}) {
  final installed = info?.installed;
  final updateReady = info != null && info.supported && updateLinkOpen;
  return [
    Sc1Check(
      'Bluetooth on the SC-1',
      true,
      '${name ?? 'The SC-1'} is connected${rssi == null ? '' : ' (signal $rssi dBm)'}.',
    ),
    if (codeRequired)
      Sc1Check(
        'Setup code',
        codeAccepted,
        codeAccepted ? 'Accepted.' : 'The SC-1 needs its setup code.',
      ),
    Sc1Check(
      'Update service on the SC-1',
      updateReady,
      updateReady
          ? (installed == null
              ? 'Ready. Its software version is not known.'
              : 'Ready. It runs $installed.')
          : 'Not available. Its software has to be updated the usual way once first.',
    ),
  ];
}

enum Sc1UpdateState {
  idle,
  receiving,
  verifying,
  installing,
  restarting,
  done,
  failed,
  rolledBack,
  unknown;

  static Sc1UpdateState parse(Object? text) => switch (text) {
    'idle' => idle,
    'receiving' => receiving,
    'verifying' => verifying,
    'installing' => installing,
    'restarting' => restarting,
    'done' => done,
    'failed' => failed,
    'rolled_back' => rolledBack,
    _ => unknown, // a newer SC-1 may know states this app does not
  };

  /// Nothing more will happen on its own: the result is in.
  bool get isFinished => this == done || this == failed || this == rolledBack;

  /// The SC-1 has the whole package and is busy with it.
  bool get isWorking =>
      this == verifying || this == installing || this == restarting;
}

class Sc1UpdateStatus {
  final Sc1UpdateState state;
  final int received;
  final int size;
  final String? version; // what the SC-1 runs
  final String? target; // what it is being updated to
  final String? error;
  final String? detail;
  const Sc1UpdateStatus({
    required this.state,
    this.received = 0,
    this.size = 0,
    this.version,
    this.target,
    this.error,
    this.detail,
  });

  factory Sc1UpdateStatus.fromJson(Map<String, dynamic> json) =>
      Sc1UpdateStatus(
        state: Sc1UpdateState.parse(json['state']),
        received: json['received'] is int ? json['received'] as int : 0,
        size: json['size'] is int ? json['size'] as int : 0,
        version: json['version'] as String?,
        target: json['target'] as String?,
        error: json['error'] as String?,
        detail: json['detail'] as String?,
      );

  factory Sc1UpdateStatus.decode(List<int> value) => Sc1UpdateStatus.fromJson(
    Map<String, dynamic>.from(jsonDecode(utf8.decode(value)) as Map),
  );

  double? get fraction => size > 0 ? (received / size).clamp(0.0, 1.0) : null;
}

enum Sc1UpdateResult { success, failed, rolledBack, cancelled }

class Sc1UpdateOutcome {
  final Sc1UpdateResult result;
  final Sc1Version? version; // what the SC-1 runs now, when it said
  final String? errorCode;
  final String? detail;
  const Sc1UpdateOutcome(
    this.result, {
    this.version,
    this.errorCode,
    this.detail,
  });

  const Sc1UpdateOutcome.failed(String code)
    : this(Sc1UpdateResult.failed, errorCode: code);

  factory Sc1UpdateOutcome.fromStatus(Sc1UpdateStatus status) => switch (status
      .state) {
    Sc1UpdateState.done => Sc1UpdateOutcome(
      Sc1UpdateResult.success,
      version: Sc1Version.tryParse(status.version),
    ),
    Sc1UpdateState.rolledBack => Sc1UpdateOutcome(
      Sc1UpdateResult.rolledBack,
      version: Sc1Version.tryParse(status.version),
      errorCode: status.error,
      detail: status.detail,
    ),
    _ => Sc1UpdateOutcome(
      Sc1UpdateResult.failed,
      version: Sc1Version.tryParse(status.version),
      errorCode: status.error,
      detail: status.detail,
    ),
  };
}

/// The words the person sees for what the SC-1 reports. The codes are the SC-1's own
/// (controller repo: ble_setup/firmware_package.py and the installer).
class Sc1UpdateText {
  static String forAdvice(
    Sc1UpdateAdvice advice, {
    Sc1Version? installed,
    Sc1UpdatePackage? package,
  }) => switch (advice) {
    Sc1UpdateAdvice.upToDate =>
      'This SC-1 already runs $installed. No update is needed.',
    Sc1UpdateAdvice.newerOnUnit =>
      'This SC-1 runs $installed, which is newer than this update (${package?.version}). Nothing to do.',
    Sc1UpdateAdvice.needsEarlierUpdate =>
      'This SC-1 runs $installed. It needs ${package?.minVersion} or newer before this update.',
    Sc1UpdateAdvice.tooLarge => 'This update is too large for this SC-1.',
    Sc1UpdateAdvice.unsupported =>
      'This SC-1 cannot take an update over Bluetooth yet. Its software has to be updated once the usual way first.',
    Sc1UpdateAdvice.noPackage =>
      'There is no update file yet. Choose one from your phone.',
    Sc1UpdateAdvice.canUpdate => '',
  };

  static String forError(String? code) => switch (code) {
    'bad_signature' =>
      'The SC-1 refused this file: it was not signed by Authentic AV.',
    'version_not_newer' => 'The SC-1 already runs this version or a newer one.',
    'too_old' =>
      'This SC-1 needs an earlier update first. Update it step by step.',
    'hash_mismatch' ||
    'size_mismatch' ||
    'corrupt' ||
    'not_zip' ||
    'file_missing' ||
    'file_unlisted' => 'The update file was damaged on the way. Try again.',
    'too_large' || 'too_many_files' => 'This update is too large for the SC-1.',
    'unsupported_format' ||
    'wrong_product' ||
    'bad_manifest' => 'This file is not an update for the SC-1 software.',
    'busy' => 'The SC-1 is already busy with an update.',
    'no_space' => 'The SC-1 does not have enough free space.',
    'health_check_failed' => 'The new version did not start correctly.',
    'new_code_rejected' =>
      'The new version does not work with this SC-1\'s settings, so it was not installed.',
    'packages_failed' =>
      'The software packages that come with the update could not be installed.',
    'unpack_failed' => 'The update file could not be unpacked. Try again.',
    'controller_not_prepared' =>
      'This SC-1 is not ready to take the software yet (its software folder, packages or service are missing). Nothing was changed. Contact Authentic AV.',
    'settings_failed' =>
      'The SC-1 could not create its settings file, so nothing was installed.',
    'not_authorized' =>
      'The SC-1 stopped accepting this phone (the setup code expired). Connect again and enter the code.',
    'no_trusted_key' =>
      'This SC-1 cannot check update files yet. Its software has to be updated the usual way once first.',
    'install_failed' => 'Installing the update failed.',
    'interrupted' =>
      'The update was interrupted, for example by a power cut. The previous version was put back.',
    'rollback_failed' =>
      'The update failed and the previous version could not be started again either. The SC-1 needs attention.',
    'timeout' => 'The SC-1 did not answer in time.',
    'not_installed' => 'The update did not finish on the SC-1.',
    _ => 'The update could not be installed.',
  };
}

/// Thrown when the Bluetooth link to the SC-1 drops. While the SC-1 restarts this is expected:
/// reconnect and call [Sc1UpdateClient.awaitResult].
class Sc1UpdateLinkLost implements Exception {
  const Sc1UpdateLinkLost();
  @override
  String toString() => 'Bluetooth connection to the SC-1 was lost.';
}

class Sc1UpdateProtocol {
  static const controlId = '4a7f0010-1c2b-4d3e-8f5a-6b7c8d9e0f10';
  static const dataId = '4a7f0011-1c2b-4d3e-8f5a-6b7c8d9e0f10';
  static const statusId = '4a7f0012-1c2b-4d3e-8f5a-6b7c8d9e0f10';
  static const frameHeaderBytes = 4;

  /// One data frame: the offset of the first byte (4 bytes, big-endian), then the bytes
  /// `data[offset, end)`.
  static Uint8List frame(int offset, Uint8List data, int end) {
    final out = Uint8List(frameHeaderBytes + end - offset);
    ByteData.sublistView(out).setUint32(0, offset, Endian.big);
    out.setRange(frameHeaderBytes, out.length, data, offset);
    return out;
  }
}

/// The Bluetooth link, as far as an update needs it. Kept small so the transfer logic can be
/// tested without a phone or an SC-1.
abstract class Sc1UpdateTransport {
  /// Package bytes that fit in one data frame.
  int get maxPayload;

  /// Notifications from the SC-1. Ends with an error (or just ends) when the link drops.
  Stream<Sc1UpdateStatus> get statuses;

  Future<Sc1UpdateStatus> readStatus();
  Future<void> writeControl(Map<String, Object?> command);

  /// A data frame, written without waiting for an answer for each one.
  Future<void> writeData(Uint8List frame);

  Future<void> close();
}

class Sc1BleUpdateTransport implements Sc1UpdateTransport {
  final BluetoothDevice _device;
  final BluetoothCharacteristic _control, _data, _status;
  final StreamController<Sc1UpdateStatus> _events;
  final List<StreamSubscription<Object?>> _subscriptions;

  Sc1BleUpdateTransport._(
    this._device,
    this._control,
    this._data,
    this._status,
    this._events,
    this._subscriptions,
  );

  /// Opens the update characteristics on a device that is already connected. Null when the
  /// SC-1 does not have them: its software is older than this feature.
  static Future<Sc1BleUpdateTransport?> open(BluetoothDevice device) async {
    final services = await device.discoverServices();
    final service =
        services
            .where((s) => s.uuid == Guid(Sc1BleSetup.serviceId))
            .firstOrNull;
    if (service == null) return null;
    BluetoothCharacteristic? find(String id) =>
        service.characteristics.where((c) => c.uuid == Guid(id)).firstOrNull;
    final control = find(Sc1UpdateProtocol.controlId);
    final data = find(Sc1UpdateProtocol.dataId);
    final status = find(Sc1UpdateProtocol.statusId);
    if (control == null || data == null || status == null) return null;

    final events = StreamController<Sc1UpdateStatus>.broadcast();
    final subscriptions = <StreamSubscription<Object?>>[
      status.onValueReceived.listen((value) {
        if (value.isEmpty || events.isClosed) return;
        try {
          events.add(Sc1UpdateStatus.decode(value));
        } catch (_) {
          /* an unreadable notification: the next one or a read recovers */
        }
      }),
      device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            !events.isClosed) {
          events.addError(const Sc1UpdateLinkLost());
          events.close();
        }
      }),
    ];
    await status.setNotifyValue(true);
    return Sc1BleUpdateTransport._(
      device,
      control,
      data,
      status,
      events,
      subscriptions,
    );
  }

  @override
  int get maxPayload =>
      (_device.mtuNow - 3 - Sc1UpdateProtocol.frameHeaderBytes).clamp(16, 500);

  @override
  Stream<Sc1UpdateStatus> get statuses => _events.stream;

  @override
  Future<Sc1UpdateStatus> readStatus() async =>
      Sc1UpdateStatus.decode(await _status.read());

  @override
  Future<void> writeControl(Map<String, Object?> command) =>
      _control.write(utf8.encode(jsonEncode(command)), withoutResponse: false);

  @override
  Future<void> writeData(Uint8List frame) =>
      _data.write(frame, withoutResponse: true);

  @override
  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    if (!_events.isClosed) await _events.close();
  }
}

/// Buffers what the SC-1 notifies, so nothing is lost between two waits.
class _StatusInbox {
  final _items = <Sc1UpdateStatus>[];
  Object? _error;
  bool _ended = false;
  Completer<void>? _waiting;
  late final StreamSubscription<Sc1UpdateStatus> _subscription;

  _StatusInbox(Stream<Sc1UpdateStatus> source) {
    _subscription = source.listen(
      (status) {
        _items.add(status);
        _wake();
      },
      onError: (Object error) {
        _error ??= error;
        _wake();
      },
      onDone: () {
        _ended = true;
        _wake();
      },
    );
  }

  void _wake() {
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  /// The next status, or null if none arrives in [timeout]. Throws when the link is gone.
  Future<Sc1UpdateStatus?> next({required Duration timeout}) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      if (_items.isNotEmpty) return _items.removeAt(0);
      if (_error != null) throw _error!;
      if (_ended) throw const Sc1UpdateLinkLost();
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) return null;
      _waiting = Completer<void>();
      await _waiting!.future.timeout(left, onTimeout: () {});
      _waiting = null;
    }
  }

  Future<void> close() => _subscription.cancel();
}

/// Carries one package to an SC-1 and reports what happens.
///
/// Failures that the SC-1 reports come back as an [Sc1UpdateOutcome]. A dropped link throws
/// [Sc1UpdateLinkLost]; a silent SC-1 throws [TimeoutException].
class Sc1UpdateClient {
  final Sc1UpdateTransport _transport;

  /// How far the phone may send ahead of what the SC-1 has confirmed.
  final int window;

  /// Silence, while data is in flight, after which the phone asks what the SC-1 holds.
  final Duration stallTimeout;

  /// How many times in a row the phone resends after silence before it gives up.
  final int maxStalls;

  /// How long the SC-1 may take to verify, install and restart.
  final Duration workTimeout;

  bool _cancelled = false;

  Sc1UpdateClient(
    this._transport, {
    this.window = 16 * 1024,
    this.stallTimeout = const Duration(seconds: 4),
    this.maxStalls = 5,
    this.workTimeout = const Duration(minutes: 4),
  });

  /// Stops the transfer at the next chance and tells the SC-1 to drop what it holds.
  void cancel() => _cancelled = true;

  Future<Sc1UpdateOutcome> send(
    Sc1UpdatePackage package, {
    void Function(Sc1UpdateStatus status)? onStatus,
  }) async {
    _cancelled = false;
    final inbox = _StatusInbox(_transport.statuses);
    try {
      if ((await _transport.readStatus()).state.isWorking) {
        return const Sc1UpdateOutcome.failed('busy');
      }
      await _transport.writeControl({
        'op': 'begin',
        'size': package.size,
        'sha256': package.sha256,
        'version': package.version.toString(),
      });
      final begun = await _await(
        inbox,
        (s) => s.state == Sc1UpdateState.receiving || s.state.isFinished,
      );
      if (begun.state != Sc1UpdateState.receiving) {
        return Sc1UpdateOutcome.fromStatus(begun);
      }
      onStatus?.call(begun);

      var acked = begun.received; // what the SC-1 confirmed
      var sent = acked; // what the phone has written
      var stalls = 0;
      while (acked < package.size) {
        if (_cancelled) return await _cancelOutcome();
        while (sent < package.size && sent - acked < window) {
          final end = math.min(sent + _transport.maxPayload, package.size);
          await _transport.writeData(
            Sc1UpdateProtocol.frame(sent, package.bytes, end),
          );
          sent = end;
          if (_cancelled) return await _cancelOutcome();
        }
        final heard = await inbox.next(timeout: stallTimeout);
        final update = heard ?? await _transport.readStatus();
        if (update.state.isFinished) return Sc1UpdateOutcome.fromStatus(update);
        if (update.state == Sc1UpdateState.idle) {
          throw const Sc1UpdateLinkLost(); // the SC-1 dropped this transfer
        }
        if (update.state.isWorking) {
          acked = package.size; // it has everything and is checking it
          onStatus?.call(update);
        } else if (update.received > acked) {
          acked = update.received;
          stalls = 0;
          onStatus?.call(update);
        } else if (heard == null) {
          // Nothing heard and nothing new: a frame was lost. Send again from what it holds.
          if (++stalls > maxStalls) {
            throw TimeoutException('The SC-1 stopped answering.');
          }
          if (update.state == Sc1UpdateState.receiving) {
            sent = acked = update.received;
          }
        }
      }

      final deadline = DateTime.now().add(workTimeout);
      while (true) {
        final heard = await inbox.next(timeout: const Duration(seconds: 3));
        final update = heard ?? await _transport.readStatus();
        onStatus?.call(update);
        if (update.state.isFinished) return Sc1UpdateOutcome.fromStatus(update);
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('The SC-1 took too long to install.');
        }
      }
    } finally {
      await inbox.close();
    }
  }

  Future<Sc1UpdateOutcome> _cancelOutcome() async {
    try {
      await _transport.writeControl({'op': 'cancel'});
    } catch (_) {
      /* the link may be gone; the SC-1 drops a half transfer by itself */
    }
    return const Sc1UpdateOutcome(Sc1UpdateResult.cancelled);
  }

  /// The next status that [accept]s, from a notification or, if none comes, from a read.
  Future<Sc1UpdateStatus> _await(
    _StatusInbox inbox,
    bool Function(Sc1UpdateStatus) accept, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final status =
          await inbox.next(timeout: const Duration(seconds: 2)) ??
          await _transport.readStatus();
      if (accept(status)) return status;
    }
    throw TimeoutException('The SC-1 did not answer.');
  }

  /// After the link dropped for the SC-1's restart: read the result once reconnected.
  /// [target] is the version that was being installed.
  static Future<Sc1UpdateOutcome> awaitResult(
    Sc1UpdateTransport transport, {
    required Sc1Version target,
    Duration timeout = const Duration(minutes: 3),
    Duration poll = const Duration(seconds: 2),
    Duration idleGrace = const Duration(seconds: 10),
    void Function(Sc1UpdateStatus status)? onStatus,
  }) async {
    final started = DateTime.now();
    DateTime? idleSince;
    while (true) {
      final status = await transport.readStatus();
      onStatus?.call(status);
      // A result kept from an earlier update, for another version, is not the answer.
      final other =
          status.target != null && Sc1Version.tryParse(status.target) != target;
      if (status.state.isFinished && !other) {
        return Sc1UpdateOutcome.fromStatus(status);
      }
      if (status.state == Sc1UpdateState.idle) {
        final running = Sc1Version.tryParse(status.version);
        if (running == target) {
          // It restarted and runs the new version, whether or not it kept the result.
          return Sc1UpdateOutcome(Sc1UpdateResult.success, version: running);
        }
        idleSince ??= DateTime.now();
        if (DateTime.now().difference(idleSince) > idleGrace) {
          return const Sc1UpdateOutcome.failed('not_installed');
        }
      } else {
        idleSince = null;
      }
      if (DateTime.now().difference(started) > timeout) {
        return const Sc1UpdateOutcome.failed('timeout');
      }
      await Future<void>.delayed(poll);
    }
  }
}
