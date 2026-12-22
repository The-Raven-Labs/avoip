import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/box_firmware_models.dart';
import 'controller_api.dart';

export '../models/box_firmware_models.dart';

// Updates the firmware of Tx/Rx boxes through the SC-1. The app never talks to
// a box: it sends the files to the SC-1 and the SC-1 updates the boxes.
//
// The firmware files are not in the app. The installer chooses them on the
// phone (Files, Drive, a download); the app reads each one to tell what it is
// before anything is sent, and the SC-1 checks them again.
//
// A box is updated in two steps: the ASPEED firmware (webfwh.bin for Tx,
// webfwc.bin for Rx), then the Authentic patch (one file for both), because
// the firmware removes the patch. The SC-1 gives each box only what it lacks.
//
// Controller contract:
//   POST /api/v1/firmware/updates            multipart: kind, expected_version,
//        device_ids (once per box), file and/or patch
//                                            -> 202 job | 409 busy | 422 reasons | 404
//   GET  /api/v1/firmware/updates/{job_id}   -> job | 404
//   GET  /api/v1/firmware/updates/current    -> job | 404
//   POST /api/v1/firmware/updates/{job_id}/cancel

// ── Known files (fingerprints only; the files are not in the app) ─────────────

/// Where the list of known files comes from. Replaced by a fake in tests.
abstract class FirmwareAssets {
  /// The manifest text, or null when there is none.
  Future<String?> manifest();
}

class BundledFirmwareAssets implements FirmwareAssets {
  const BundledFirmwareAssets();
  static const String path = 'assets/firmware/manifest.json';

  @override
  Future<String?> manifest() async {
    try {
      return await rootBundle.loadString(path);
    } catch (_) {
      return null;
    }
  }
}

/// The firmware files the app knows by their sha256. A known file is used
/// with the version the list gives; any other file is read to tell what it
/// is, and the installer says which version it installs.
class KnownFirmwareList {
  final List<KnownFirmware> files;

  /// Set when the list is missing or can't be read.
  final String? problem;

  const KnownFirmwareList(this.files, [this.problem]);

  static const KnownFirmwareList empty = KnownFirmwareList([]);

  static Future<KnownFirmwareList> load([
    FirmwareAssets assets = const BundledFirmwareAssets(),
  ]) async {
    final text = await assets.manifest();
    if (text == null) {
      return const KnownFirmwareList(
        [],
        'This app has no list of known firmware files.',
      );
    }
    return parse(text);
  }

  static final RegExp _sha = RegExp(r'^[0-9a-f]{64}$');

  static KnownFirmwareList parse(String manifest) {
    const unreadable = KnownFirmwareList(
      [],
      'The list of known firmware files in this app cannot be read.',
    );
    final Object? decoded;
    try {
      decoded = jsonDecode(manifest);
    } on FormatException {
      return unreadable;
    }
    final list = decoded is Map ? decoded['packages'] : null;
    if (list is! List) return unreadable;
    final files = <KnownFirmware>[];
    for (final item in list) {
      if (item is! Map) continue;
      String? text(String key) {
        final v = item[key]?.toString().trim();
        return v == null || v.isEmpty ? null : v;
      }

      final sha = text('sha256')?.toLowerCase() ?? '';
      final file = text('file') ?? '';
      final size = item['size'];
      if (!_sha.hasMatch(sha) || file.isEmpty) continue;
      if (text('kind') == 'patch') {
        final name = text('patch') ?? file;
        files.add(
          KnownFirmware(
            role: FirmwareFileRole.patch,
            file: file,
            sha256: sha,
            patchName: name,
            size: size is int && size > 0 ? size : null,
          ),
        );
        continue;
      }
      final kind = FirmwareKind.parse(text('kind'));
      final version = FirmwareVersion.normalize(text('version'));
      // An entry that can't be used is left out.
      if (kind == null || version == null) continue;
      files.add(
        KnownFirmware(
          role: FirmwareFileRole.firmware,
          kind: kind,
          version: version,
          build: text('build'),
          file: file,
          sha256: sha,
          size: size is int && size > 0 ? size : null,
        ),
      );
    }
    return KnownFirmwareList(files);
  }

  KnownFirmware? bySha(String sha256) {
    for (final f in files) {
      if (f.sha256 == sha256) return f;
    }
    return null;
  }

  /// The newest firmware version the app knows for this kind: the version a
  /// patch sent on its own goes on.
  String? newestVersion(FirmwareKind kind) {
    String? best;
    for (final f in files) {
      if (f.kind != kind || f.version == null) continue;
      if (best == null ||
          (FirmwareVersion.compare(f.version, null, best, null) ?? 0) > 0) {
        best = f.version;
      }
    }
    return best;
  }
}

// ── Reading a chosen file ───────────────────────────────────────────────────

/// What the app found inside a file: its sha256, and what it is or why it
/// can't be used. Plain data, so it can come back from another isolate.
class FirmwareFileFacts {
  final String sha256;
  final FirmwareFileRole? role;
  final FirmwareKind? kind;
  final String? patchName;

  /// Why the file can't be used; null when it can.
  final String? problem;

  const FirmwareFileFacts({
    required this.sha256,
    this.role,
    this.kind,
    this.patchName,
    this.problem,
  });
}

class FirmwareFileReader {
  /// Largest file the SC-1 takes (its FIRMWARE_MAX_PACKAGE_MB).
  static const int maxBytes = 40 * 1024 * 1024;

  /// Largest a file may unpack to before it is refused.
  static const int _maxUnpacked = 4 * maxBytes;

  static const Set<String> _fullImages = {
    'mtdblkboot',
    'mtdblkkernel',
    'mtdblkrootfs',
  };
  static const Map<FirmwareKind, String> _platform = {
    FirmwareKind.rx: 'ast1530-c-v',
    FirmwareKind.tx: 'ast1530-h-v',
  };
  static final RegExp _marker = RegExp(r'AUTHENTIC_PATCH\s*=\s*"([^"]*)"');

  /// Reads a chosen file and says what it is. A known file takes its version
  /// from the list; any other firmware comes back with no version, for the
  /// installer to give. Throws [FirmwareFailure] (fileProblem) in plain
  /// English when the file can't be used.
  static Future<FirmwareFile> read(
    String name,
    Uint8List bytes,
    KnownFirmwareList known,
  ) async {
    if (bytes.isEmpty) throw _problem('The file is empty.');
    if (bytes.length > maxBytes) {
      throw _problem(
        'The file is ${(bytes.length / 1048576).toStringAsFixed(1)} MB; the '
        'largest a box takes is ${maxBytes ~/ 1048576} MB.',
      );
    }
    // Unpacking a 13 MB file takes a moment: keep it off the screen's thread.
    final facts =
        bytes.length > 256 * 1024
            ? await compute(inspect, bytes)
            : inspect(bytes);
    final match = known.bySha(facts.sha256);
    if (match != null) {
      return FirmwareFile(
        name: name,
        bytes: bytes,
        sha256: facts.sha256,
        role: match.role,
        known: true,
        kind: match.kind,
        version: match.version,
        build: match.build,
        patchName: match.patchName,
      );
    }
    if (facts.problem != null) throw _problem(facts.problem!);
    return FirmwareFile(
      name: name,
      bytes: bytes,
      sha256: facts.sha256,
      role: facts.role!,
      known: false,
      kind: facts.kind,
      patchName: facts.patchName,
    );
  }

  static FirmwareFailure _problem(String message) =>
      FirmwareFailure(FirmwareFailureKind.fileProblem, message);

  /// Looks inside a webfw package (a gzip tar holding flash.sh and mtdblk
  /// images), the same way the SC-1 does. Never throws.
  @visibleForTesting
  static FirmwareFileFacts inspect(Uint8List bytes) {
    final sha = crypto.sha256.convert(bytes).toString();
    FirmwareFileFacts refuse(String why) =>
        FirmwareFileFacts(sha256: sha, problem: why);
    const notFirmware = 'This is not a firmware file for VTX1 or VRX1 boxes.';
    if (bytes.length < 2 || bytes[0] != 0x1f || bytes[1] != 0x8b) {
      return refuse(notFirmware);
    }
    final Map<String, ArchiveFile> entries;
    try {
      final tar = _gunzip(bytes);
      if (tar == null) {
        return refuse('This file unpacks to far more than a firmware file.');
      }
      entries = _tarEntries(tar);
    } catch (_) {
      return refuse(notFirmware);
    }
    final script = entries['flash.sh'];
    if (script == null) return refuse(notFirmware);
    final images = entries.keys.where((n) => n.startsWith('mtdblk')).toSet();
    if (images.contains('mtdblkkernel') && images.contains('mtdblkrootfs')) {
      final code = utf8
          .decode(script.content, allowMalformed: true)
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('#'));
      final kinds = {
        for (final e in _platform.entries)
          if (code.any((l) => l.contains(e.value))) e.key,
      };
      if (kinds.length != 1) {
        return refuse(
          'This firmware file does not say clearly which kind of box it is '
          'for.',
        );
      }
      return FirmwareFileFacts(
        sha256: sha,
        role: FirmwareFileRole.firmware,
        kind: kinds.single,
      );
    }
    final patchImage = entries['mtdblkrootfsp'];
    if (patchImage == null || images.intersection(_fullImages).isNotEmpty) {
      return refuse(notFirmware);
    }
    String? page;
    try {
      final inner = _gunzip(patchImage.content);
      final www = inner == null ? null : _tarEntries(inner)['www/index.html'];
      if (www != null) page = utf8.decode(www.content, allowMalformed: true);
    } catch (_) {
      page = null;
    }
    final name = page == null ? null : _marker.firstMatch(page)?.group(1);
    if (name == null || name.trim().isEmpty || name.contains('__AUTHENTIC')) {
      return refuse(
        'This patch does not carry an Authentic patch name, so the boxes '
        'could not be checked afterwards.',
      );
    }
    return FirmwareFileFacts(
      sha256: sha,
      role: FirmwareFileRole.patch,
      patchName: name.trim(),
    );
  }

  static Uint8List? _gunzip(List<int> bytes) {
    final out = GZipDecoder().decodeBytes(bytes);
    return out.length > _maxUnpacked ? null : out;
  }

  /// The files in a tar, by their path without a leading "./".
  static Map<String, ArchiveFile> _tarEntries(Uint8List tar) {
    final archive = TarDecoder().decodeBytes(tar);
    return {
      for (final f in archive.files)
        if (f.isFile) _clean(f.name): f,
    };
  }

  static String _clean(String name) {
    var n = name;
    while (n.startsWith('./')) {
      n = n.substring(2);
    }
    while (n.startsWith('/')) {
      n = n.substring(1);
    }
    return n;
  }
}

// ── Upload request ─────────────────────────────────────────────────────────

/// One file part of the upload.
class UploadPart {
  final String field;
  final String filename;
  final Uint8List bytes;
  const UploadPart(this.field, this.filename, this.bytes);
}

/// The multipart/form-data upload, written by hand because the standard
/// request can't repeat a field (device_ids).
class FirmwareUploadRequest extends http.BaseRequest {
  final List<MapEntry<String, String>> fields;
  final List<UploadPart> parts;
  final String boundary;

  late final List<Uint8List> _chunks;

  FirmwareUploadRequest(
    Uri url, {
    required this.fields,
    required this.parts,
    String? boundary,
  }) : boundary =
           boundary ?? 'authenticav-${DateTime.now().microsecondsSinceEpoch}',
       super('POST', url) {
    Uint8List text(String s) => Uint8List.fromList(utf8.encode(s));
    final head = StringBuffer();
    for (final f in fields) {
      head
        ..write('--${this.boundary}\r\n')
        ..write('Content-Disposition: form-data; name="${f.key}"\r\n\r\n')
        ..write('${f.value}\r\n');
    }
    _chunks = [text(head.toString())];
    for (final p in parts) {
      final safeName = p.filename.replaceAll(RegExp(r'["\r\n]'), '_');
      _chunks
        ..add(
          text(
            '--${this.boundary}\r\n'
            'Content-Disposition: form-data; name="${p.field}"; '
            'filename="$safeName"\r\n'
            'Content-Type: application/octet-stream\r\n\r\n',
          ),
        )
        ..add(p.bytes)
        ..add(text('\r\n'));
    }
    _chunks.add(text('--${this.boundary}--\r\n'));
    headers['content-type'] = 'multipart/form-data; boundary=${this.boundary}';
    contentLength = _chunks.fold<int>(0, (sum, c) => sum + c.length);
  }

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(Stream.fromIterable(_chunks));
  }
}

// ── The controller's firmware API ──────────────────────────────────────────

abstract class BoxFirmwareService {
  /// The job that is running, or the last one the SC-1 remembers. Null when
  /// there is none. Throws [FirmwareFailure] (unsupported when the SC-1's
  /// software doesn't have this feature).
  Future<FwJob?> current();

  Future<FwJob> job(String jobId);

  /// Starts an update of [deviceIds] (all of [kind]). [firmware] and/or
  /// [patch] are sent; [expectedVersion] is what every box must run
  /// afterwards.
  Future<FwJob> start({
    required FirmwareKind kind,
    required String expectedVersion,
    required List<String> deviceIds,
    FirmwareFile? firmware,
    FirmwareFile? patch,
  });

  /// Stops starting new boxes. Boxes already being updated finish.
  Future<void> cancel(String jobId);
}

class HttpBoxFirmwareService implements BoxFirmwareService {
  final http.Client _client;
  final String Function() _baseUrl;
  final Duration uploadTimeout;
  final Duration requestTimeout;

  HttpBoxFirmwareService({
    http.Client? client,
    String Function()? baseUrl,
    this.uploadTimeout = const Duration(minutes: 5),
    this.requestTimeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? (() => ApiConfig.baseUrl);

  static const String _updates = '/api/v1/firmware/updates';

  Uri _uri(String path) => Uri.parse('${_baseUrl()}$path');

  Future<http.Response> _send(
    Future<http.Response> Function() call,
    Duration timeout,
  ) async {
    try {
      return await call().timeout(timeout);
    } on TimeoutException {
      throw const FirmwareFailure(
        FirmwareFailureKind.timedOut,
        'The SC-1 took too long to answer.',
      );
    } on FirmwareFailure {
      rethrow;
    } catch (e) {
      debugPrint('BoxFirmwareService: $e');
      throw FirmwareFailure(
        FirmwareFailureKind.unreachable,
        "Couldn't reach the SC-1 at ${ApiConfig.ip}. Check the Wi-Fi "
        'connection and try again.',
      );
    }
  }

  Future<http.Response> _get(String path, [Duration? timeout]) => _send(
    () =>
        _client.get(_uri(path), headers: const {'accept': 'application/json'}),
    timeout ?? requestTimeout,
  );

  static bool _ok(http.Response r) => r.statusCode >= 200 && r.statusCode < 300;

  @override
  Future<FwJob?> current() async {
    final response = await _get('$_updates/current');
    if (_ok(response)) return _parseJob(response.body);
    if (response.statusCode == 404) {
      // The SC-1 may answer 404 on purpose when no update has run, or because
      // its software doesn't have the feature. Tell them apart.
      if (_hasOwnNotFoundReason(response.body)) return null;
      if (await _featureListed()) return null;
      throw const FirmwareFailure(
        FirmwareFailureKind.unsupported,
        'This SC-1 needs a software update before it can update box firmware.',
        statusCode: 404,
      );
    }
    throw failureFor(response.statusCode, response.body);
  }

  // A missing route answers {"detail":"Not Found"}; anything else was said on
  // purpose by a controller that has the feature.
  static bool _hasOwnNotFoundReason(String body) {
    try {
      final detail = (jsonDecode(body) as Map)['detail'];
      return detail is String &&
          detail.trim().isNotEmpty &&
          detail.trim().toLowerCase() != 'not found';
    } catch (_) {
      return false;
    }
  }

  Future<bool> _featureListed() async {
    try {
      final r = await _get('/openapi.json', const Duration(seconds: 5));
      return _ok(r) && r.body.contains(_updates);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<FwJob> job(String jobId) async {
    final response = await _get('$_updates/${Uri.encodeComponent(jobId)}');
    if (_ok(response)) return _parseJob(response.body)!;
    if (response.statusCode == 404) {
      throw const FirmwareFailure(
        FirmwareFailureKind.notFound,
        'The SC-1 no longer has this update.',
        statusCode: 404,
      );
    }
    throw failureFor(response.statusCode, response.body);
  }

  @override
  Future<FwJob> start({
    required FirmwareKind kind,
    required String expectedVersion,
    required List<String> deviceIds,
    FirmwareFile? firmware,
    FirmwareFile? patch,
  }) async {
    if (firmware == null && patch == null) {
      throw const FirmwareFailure(
        FirmwareFailureKind.fileProblem,
        'Choose a firmware file first.',
      );
    }
    final request = FirmwareUploadRequest(
      _uri(_updates),
      fields: [
        MapEntry('kind', kind.wire),
        MapEntry('expected_version', expectedVersion),
        for (final id in deviceIds) MapEntry('device_ids', id),
      ],
      parts: [
        if (firmware != null) UploadPart('file', firmware.name, firmware.bytes),
        if (patch != null) UploadPart('patch', patch.name, patch.bytes),
      ],
    )..headers['accept'] = 'application/json';
    final response = await _send(() async {
      final streamed = await _client.send(request);
      return http.Response.fromStream(streamed);
    }, uploadTimeout);
    if (response.statusCode == 202 || _ok(response)) {
      return _parseJob(response.body)!;
    }
    throw failureFor(response.statusCode, response.body);
  }

  @override
  Future<void> cancel(String jobId) async {
    final response = await _send(
      () => _client.post(
        _uri('$_updates/${Uri.encodeComponent(jobId)}/cancel'),
        headers: const {'accept': 'application/json'},
      ),
      requestTimeout,
    );
    if (_ok(response)) return;
    if (response.statusCode == 404) {
      throw const FirmwareFailure(
        FirmwareFailureKind.notFound,
        'The SC-1 no longer has this update.',
        statusCode: 404,
      );
    }
    throw failureFor(response.statusCode, response.body);
  }

  FwJob? _parseJob(String body) {
    try {
      return FwJob.parse(body);
    } on FormatException {
      throw const FirmwareFailure(
        FirmwareFailureKind.other,
        'The SC-1 sent an answer the app cannot read.',
      );
    }
  }

  /// Turns an error answer into something to show.
  @visibleForTesting
  static FirmwareFailure failureFor(int status, String body) {
    switch (status) {
      case 404:
      case 405:
        return FirmwareFailure(
          FirmwareFailureKind.unsupported,
          'This SC-1 needs a software update before it can update box '
          'firmware.',
          statusCode: status,
        );
      case 409:
        final why = _detailText(body);
        return FirmwareFailure(
          FirmwareFailureKind.busy,
          'Another firmware update is already running on this SC-1. Wait for '
          'it to finish.',
          reasons: why == null ? const [] : [why],
          statusCode: status,
        );
      case 422:
        final reasons = parseReasons(body);
        return FirmwareFailure(
          FirmwareFailureKind.rejected,
          reasons.isEmpty
              ? 'The SC-1 did not accept this update.'
              : 'The SC-1 did not start the update:',
          reasons: reasons,
          statusCode: status,
        );
      default:
        return FirmwareFailure(
          FirmwareFailureKind.other,
          ControllerApiException.messageFor(
            status,
            body,
            feature: 'firmware update',
          ),
          statusCode: status,
        );
    }
  }

  static String? _detailText(String body) {
    try {
      final decoded = jsonDecode(body);
      final detail = decoded is Map ? decoded['detail'] : null;
      if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    } catch (_) {}
    return null;
  }

  /// The reasons in a 422 answer. It may be a list, or `{"detail": ...}`
  /// holding a text, a list or an object; items may be texts or objects.
  @visibleForTesting
  static List<String> parseReasons(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      final text = body.trim();
      return text.isEmpty || text.length > 300 ? const [] : [text];
    }
    if (decoded is Map) {
      decoded =
          decoded['detail'] ??
          decoded['reasons'] ??
          decoded['errors'] ??
          decoded['message'];
    }
    final out = <String>[];
    void add(Object? item) {
      if (item == null) return;
      if (item is String) {
        if (item.trim().isNotEmpty) out.add(item.trim());
      } else if (item is List) {
        item.forEach(add);
      } else if (item is Map) {
        final reason = [
          item['reason'],
          item['message'],
          item['msg'],
          item['detail'],
          item['error'],
        ].firstWhere(
          (v) => v is String && v.trim().isNotEmpty,
          orElse: () => null,
        );
        final who = [item['name'], item['ip'], item['device_id']].firstWhere(
          (v) => v is String && v.trim().isNotEmpty,
          orElse: () => null,
        );
        final loc = item['loc'];
        final field =
            loc is List
                ? loc.whereType<String>().where((s) => s != 'body').lastOrNull
                : null;
        if (reason == null) {
          if (who != null) out.add('$who: not accepted');
          return;
        }
        final prefix = who ?? field;
        out.add(prefix == null ? '$reason' : '$prefix: $reason');
      } else {
        out.add(item.toString());
      }
    }

    add(decoded);
    return out;
  }
}
