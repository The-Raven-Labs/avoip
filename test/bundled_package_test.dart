import 'dart:io';

import 'package:authenticav/services/sc1_update.dart';
import 'package:flutter_test/flutter_test.dart';

/// The update package built into the app (assets/updates/sc1-update.zip) is what the button sends.
/// A wrong file there would only show up on a phone in front of an SC-1: this catches it earlier.
void main() {
  final file = File('assets/updates/sc1-update.zip');

  test('the package built into the app is one the app can send', () {
    if (!file.existsSync()) {
      markTestSkipped('no package is built into the app yet');
      return;
    }

    final package = Sc1UpdatePackage.parse(file.readAsBytesSync());

    expect(package.version.toString(), matches(RegExp(r'^\d+\.\d+\.\d+$')));
    expect(package.size, greaterThan(0));
    expect(package.size, lessThan(Sc1UpdatePackage.maxBytes));
    expect(package.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
  });
}
