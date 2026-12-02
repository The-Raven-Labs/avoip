import 'package:authenticav/config/api_config.dart';
import 'package:authenticav/screens/server_setup_screen.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone that is on no SC-1's Wi-Fi: network discovery finds nothing (there
/// is no discovery plugin in a test) and the phone is not on the hotspot.
Widget screen({required bool isAdmin, bool returnToApp = false}) {
  ApiConfig.useHotspotForTesting(phoneOnHotspot: false);
  return ServerSetupScreen(
    isAdmin: isAdmin,
    returnToApp: returnToApp,
    softwareUpdate: (_) => const Scaffold(body: Text('update screen')),
    app: (_) => const Scaffold(body: Text('main app')),
  );
}

Future<void> openWhileLooking(
  WidgetTester tester, {
  required bool isAdmin,
  bool returnToApp = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(home: screen(isAdmin: isAdmin, returnToApp: returnToApp)),
  );
  await tester.pump();
}

/// "Looking for your SC-1..." spins until the search gives up, so it never
/// settles: step time forward (and let the plugin calls fail) instead.
Future<void> waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}

void main() {
  group('while the app looks for a controller on the Wi-Fi', () {
    testWidgets('an admin can already start a Bluetooth update', (
      tester,
    ) async {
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

    testWidgets('Skip opens the app at once', (tester) async {
      await openWhileLooking(tester, isAdmin: true);

      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      expect(find.text('main app'), findsOneWidget);
    });
  });

  group('finding no controller is not a dead end', () {
    for (final isAdmin in [true, false]) {
      testWidgets('the app opens by itself (admin: $isAdmin)', (tester) async {
        await openWhileLooking(tester, isAdmin: isAdmin);

        await waitFor(tester, find.text('main app'));

        // There is no page that says "not found" and asks what to do.
        expect(find.text('No SC-1 found'), findsNothing);
        expect(find.text('Set Up New SC-1'), findsNothing);
      });
    }
  });

  group('opened from the app to find a controller', () {
    testWidgets('it shows where to look and how to set up Wi-Fi', (
      tester,
    ) async {
      await openWhileLooking(tester, isAdmin: true, returnToApp: true);

      await waitFor(tester, find.text('Connect to Existing SC-1'));

      expect(find.text('Controllers on this network'), findsOneWidget);
      expect(find.text('Set Up New SC-1 instead'), findsOneWidget);
      expect(find.text('main app'), findsNothing); // it does not open the app again
    });

    testWidgets('Cancel closes it and says nothing was connected', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder:
                            (_) => screen(isAdmin: true, returnToApp: true),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(result, isFalse);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('does not offer the update twice (the app has it)', (
      tester,
    ) async {
      await openWhileLooking(tester, isAdmin: true, returnToApp: true);

      expect(find.text('Update SC-1 Software (Bluetooth)'), findsNothing);
    });
  });

  // The page background is white: white text on it (left over from the old
  // dark theme) was invisible on a phone.
  testWidgets('the text on the connect page can be read', (tester) async {
    await openWhileLooking(tester, isAdmin: true, returnToApp: true);
    await waitFor(tester, find.text('Connect to Existing SC-1'));

    Color colorOf(Finder finder) => tester.widget<Text>(finder).style!.color!;

    final title = find.text('Controllers on this network');
    final hint = find.textContaining('No controller found');
    expect(
      contrastRatio(colorOf(title), AppTheme.brandBackgroundSecondary),
      greaterThanOrEqualTo(4.5),
      reason: 'the heading of the list',
    );
    expect(
      contrastRatio(colorOf(hint), AppTheme.brandBackgroundSecondary),
      greaterThanOrEqualTo(4.5),
      reason: 'the hint under it',
    );
    final intro = find.textContaining('Pick the controller');
    expect(
      contrastRatio(colorOf(intro), AppTheme.backgroundLight),
      greaterThanOrEqualTo(4.5),
      reason: 'the line under the page title',
    );
  });
}

/// WCAG contrast ratio between two colors: 4.5 is the minimum for body text.
double contrastRatio(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}
