import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:authenticav/services/sc1_update.dart';

/// Bytes that do not compress, so a package is about as big as `padding` says.
Uint8List noise(int length) {
  var x = 12345;
  return Uint8List.fromList(
    List.generate(length, (_) {
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      return (x >> 16) & 0xff;
    }),
  );
}

/// A zip shaped like the ones deploy/make_firmware.py builds (the app only reads the manifest).
Uint8List zipOf(
  Map<String, Object?> manifest, {
  int padding = 0,
  Map<String, Object?>? override,
}) {
  final archive =
      Archive()
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            utf8.encode(jsonEncode({...manifest, ...?override})),
          ),
        )
        ..addFile(ArchiveFile.string('manifest.sig', 'c2ln'))
        ..addFile(ArchiveFile.bytes('controller.tar.gz', noise(padding)));
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

final goodManifest = <String, Object?>{
  'format': 1,
  'product': 'authenticav-controller',
  'version': '1.1.0',
  'min_version': '1.0.0',
  'commit': 'c113330',
  'notes': 'Faster scans',
  'files': {
    'controller.tar.gz': {'sha256': 'a' * 64, 'size': 1},
  },
};

Sc1UpdatePackage packageOf(int padding) =>
    Sc1UpdatePackage.parse(zipOf(goodManifest, padding: padding));
