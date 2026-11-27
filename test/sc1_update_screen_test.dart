import 'package:authenticav/screens/sc1_update_screen.dart';
import 'package:authenticav/services/sc1_ble_setup.dart';
import 'package:authenticav/services/sc1_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sc1_update_fixtures.dart';

/// No Bluetooth in a test: it finds nothing and touches no platform plugin.
class NoBluetooth extends Sc1BleSetup {
  @override
  Future<void> scan({Duration timeout = const Duration(seconds: 15)}) async {}

  @override
  Future<void> dispose() async {}
}

Future<void> open(
  WidgetTester tester,
  Future<Sc1UpdatePackage?> Function() loadPackage,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Sc1UpdateScreen(ble: NoBluetooth(), loadPackage: loadPackage),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the update that is in the app and what to do without an SC-1', (
    tester,
  ) async {
    final package = packageOf(2048);

    await open(tester, () async => package);

    expect(find.text('SC-1 software update'), findsOneWidget);
    expect(find.text('Update package: 1.1.0'), findsOneWidget);
    expect(find.textContaining('Faster scans'), findsOneWidget);
    expect(find.text('Controllers nearby'), findsOneWidget);
    expect(find.textContaining('No SC-1 found'), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);
  });

  testWidgets('says so when no update was put in the app', (tester) async {
    await open(tester, () async => null);

    expect(find.text('No update package in this app'), findsOneWidget);
    expect(find.textContaining('assets/updates/'), findsOneWidget);
  });

  testWidgets('says what is wrong with a file that is not an update', (tester) async {
    await open(
      tester,
      () async => throw const Sc1UpdateFormatException('This file is not a ZIP package.'),
    );

    expect(find.textContaining('cannot be used'), findsOneWidget);
    expect(find.text('This file is not a ZIP package.'), findsOneWidget);
  });
}
