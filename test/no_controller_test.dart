import 'package:authenticav/modules/utilities_module.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:authenticav/widgets/no_controller_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app opens with no controller found: what it shows, and what it does not
/// pretend to do. (This test file never sets a controller, so none is saved.)
void main() {
  group('the "not connected" banner', () {
    Future<void> show(
      WidgetTester tester, {
      VoidCallback? onFind,
      VoidCallback? onUpdate,
    }) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoControllerBanner(onFind: onFind ?? () {}, onUpdate: onUpdate),
          ),
        ),
      );
    }

    testWidgets('says what is missing and that an update needs no Wi-Fi', (
      tester,
    ) async {
      await show(tester);

      expect(
        find.text('Not connected to an SC-1 over Wi-Fi'),
        findsOneWidget,
      );
      expect(find.textContaining('needs only Bluetooth'), findsOneWidget);
    });

    testWidgets('Find SC-1 asks the app to look for the controller', (
      tester,
    ) async {
      var asked = 0;
      await show(tester, onFind: () => asked++);

      await tester.tap(find.text('Find SC-1'));

      expect(asked, 1);
    });

    testWidgets('the Bluetooth update is offered only when allowed', (
      tester,
    ) async {
      await show(tester);
      expect(find.text('Update SC-1 (Bluetooth)'), findsNothing);

      var started = 0;
      await show(tester, onUpdate: () => started++);
      await tester.tap(find.text('Update SC-1 (Bluetooth)'));

      expect(started, 1);
    });

    testWidgets('its text can be read on its background', (tester) async {
      await show(tester, onUpdate: () {});

      double contrast(Color a, Color b) {
        final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
        final darker = identical(lighter, a) ? b : a;
        return (lighter.computeLuminance() + 0.05) /
            (darker.computeLuminance() + 0.05);
      }

      Color colorOf(Finder finder) => tester.widget<Text>(finder).style!.color!;

      for (final finder in [
        find.text('Not connected to an SC-1 over Wi-Fi'),
        find.textContaining('needs only Bluetooth'),
      ]) {
        expect(
          contrast(colorOf(finder), AppTheme.brandPrimarySoft),
          greaterThanOrEqualTo(4.5),
        );
      }
    });
  });

  group('Utilities without a controller', () {
    Future<void> open(WidgetTester tester) => tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: UtilitiesModule())),
    );

    testWidgets('offers the Bluetooth update and nothing that needs a controller', (
      tester,
    ) async {
      await open(tester);
      await tester.pump();

      expect(find.text('SC-1 software update'), findsOneWidget);
      expect(find.text('Update SC-1'), findsOneWidget);
      // No spinner that never ends, no error about an address that does not exist.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('Live status read from each box'), findsNothing);
      expect(
        find.textContaining('needs the Wi-Fi connection'),
        findsOneWidget,
      );
      // A factory reset is a request to the controller.
      expect(find.text('Factory reset'), findsNothing);
      expect(find.text('Full Reset'), findsNothing);
    });
  });
}
