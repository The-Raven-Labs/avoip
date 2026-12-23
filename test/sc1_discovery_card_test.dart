import 'package:authenticav/modules/discovery_module.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:authenticav/widgets/sc1_discovery_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Discovery shows the SC-1 the phone uses (John, 2026-12-23: "the SC1 does
/// not show up in discovery", "the CX filter should be changed to SC1").
/// The Discovery screen itself needs the sqflite plugin, so its card and
/// filters are tested here.
void main() {
  Future<void> show(
    WidgetTester tester,
    Sc1Link link, {
    String name = 'SC1-2063',
    Size size = const Size(375, 700),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder:
            (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: textScale,
              maxScaleFactor: textScale,
              child: child!,
            ),
        home: Scaffold(
          body: ListView(
            children: [
              Sc1DiscoveryCard(name: name, ip: '192.168.168.36', link: link),
            ],
          ),
        ),
      ),
    );
  }

  test('the filters are All, RX, TX and SC1: no CX', () {
    expect(discoveryFilters, ['All', 'RX', 'TX', 'SC1']);
  });

  testWidgets('shows the SC-1 by name and address, with no Adopt button', (
    tester,
  ) async {
    await show(tester, Sc1Link.online);

    expect(find.text('SC1-2063'), findsOneWidget);
    expect(find.text('SC1'), findsOneWidget);
    expect(find.text('192.168.168.36'), findsOneWidget);
    expect(find.text('Adopt'), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
  });

  testWidgets('an SC-1 that answered is online and connected', (tester) async {
    await show(tester, Sc1Link.online);

    expect(find.text('Online'), findsOneWidget);
    expect(find.text('Connected ✓'), findsOneWidget);
    expect(find.text("Can't reach"), findsNothing);
  });

  testWidgets('an SC-1 that does not answer says so', (tester) async {
    await show(tester, Sc1Link.unreachable);

    expect(find.text("Can't reach"), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
  });

  testWidgets('before the SC-1 answers it claims nothing', (tester) async {
    await show(tester, Sc1Link.checking);

    expect(find.text('Checking...'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
    expect(find.text('Connected ✓'), findsNothing);
    expect(find.text('Not connected'), findsNothing);
  });

  for (final link in Sc1Link.values) {
    testWidgets('fits a small phone at 1.3x text (${link.name})', (
      tester,
    ) async {
      await show(
        tester,
        link,
        name: 'SC1-273e385e-boardroom-north-wing',
        size: const Size(320, 568),
        textScale: 1.3,
      );

      expect(tester.takeException(), isNull);
    });
  }
}
