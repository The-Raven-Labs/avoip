import 'package:authenticav/config/api_config.dart';
import 'package:authenticav/screens/server_setup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone that is on no SC-1's Wi-Fi: network discovery finds nothing (there
/// is no discovery plugin in a test) and the phone is not on the hotspot.
Future<void> openWhileLooking(
  WidgetTester tester, {
  required bool isAdmin,
}) async {
  ApiConfig.useHotspotForTesting(phoneOnHotspot: false);
  await tester.pumpWidget(
    MaterialApp(
      home: ServerSetupScreen(
        isAdmin: isAdmin,
        softwareUpdate: (_) => const Scaffold(body: Text('update screen')),
      ),
    ),
  );
  await tester.pump();
}

Future<void> openWithNoSc1OnTheWifi(
  WidgetTester tester, {
  required bool isAdmin,
}) async {
  await openWhileLooking(tester, isAdmin: isAdmin);
  // "Looking for your SC-1..." spins until the search gives up, so it never
  // settles: step time forward (and let the plugin calls fail) instead.
  final noSc1 = find.text('No SC-1 found');
  for (var i = 0; i < 200 && noSc1.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(noSc1, findsOneWidget);
}

void main() {
  testWidgets('while the app is still looking on the Wi-Fi, an admin can already '
      'start a Bluetooth update', (tester) async {
    await openWhileLooking(tester, isAdmin: true);

    expect(find.text('Looking for your SC-1...'), findsOneWidget);
    await tester.tap(find.text('Update SC-1 Software (Bluetooth)'));
    await tester.pumpAndSettle();

    expect(find.text('update screen'), findsOneWidget);
  });

  testWidgets('the same button is for admins only', (tester) async {
    await openWhileLooking(tester, isAdmin: false);

    expect(find.text('Looking for your SC-1...'), findsOneWidget);
    expect(find.text('Update SC-1 Software (Bluetooth)'), findsNothing);
    expect(find.text('Skip'), findsOneWidget);
  });

  testWidgets(
    'with no SC-1 on the Wi-Fi an admin can still update one over Bluetooth',
    (tester) async {
      await openWithNoSc1OnTheWifi(tester, isAdmin: true);

      expect(find.text('No SC-1 found'), findsOneWidget);
      final update = find.text('Update SC-1 Software');
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();

      expect(find.text('update screen'), findsOneWidget);
    },
  );

  testWidgets('the update is for admins only, as in Utilities', (
    tester,
  ) async {
    await openWithNoSc1OnTheWifi(tester, isAdmin: false);

    expect(find.text('No SC-1 found'), findsOneWidget);
    expect(find.text('Update SC-1 Software'), findsNothing);
    expect(find.text('Set Up New SC-1'), findsOneWidget);
  });
}
