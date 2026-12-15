import 'package:authenticav/logic/app_state.dart';
import 'package:authenticav/models/device_model.dart';
import 'package:authenticav/modules/configuration_module.dart';
import 'package:authenticav/screens/login_screen.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Punch list from testing: Sign-in text running off the card, and a
/// Configuration page where nothing could be tapped.
void main() {
  testWidgets('sign-in fits on a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(375, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder:
            (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: 1.3,
              maxScaleFactor: 1.3,
              child: child!,
            ),
        home: const LoginScreen(),
      ),
    );
    await tester.pump();

    // A RenderFlex overflow would have thrown while laying out.
    expect(tester.takeException(), isNull);
    expect(find.text('Forgot Password?'), findsOneWidget);
    expect(find.text('Remember me'), findsOneWidget);
    // The hint is short enough to show whole beside the eye icon.
    expect(find.text('Your password'), findsOneWidget);

    final forgot = tester.getRect(find.text('Forgot Password?'));
    final card = tester.getRect(find.text('Sign In'));
    expect(forgot.right, lessThanOrEqualTo(375 - 16));
    expect(card.right, lessThanOrEqualTo(375));
  });

  group('Configuration', () {
    final device = Device(
      id: 'aa:bb:cc',
      name: 'Auth-VRX-1_44',
      ip: '192.168.1.44',
      type: DeviceType.rx,
      status: DeviceStatus.online,
      location: 'Lobby',
    );

    setUp(() {
      AppState.instance.sources.clear();
      AppState.instance.destinationsByLocation
        ..clear()
        ..['Lobby'] = [device];
    });

    tearDown(() {
      AppState.instance.destinationsByLocation.clear();
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: ConfigurationModule()),
        ),
      );
      await tester.pump();
    }

    testWidgets('tapping a device card opens its editor', (tester) async {
      await open(tester);

      await tester.tap(find.text('Auth-VRX-1_44'));
      await tester.pumpAndSettle();

      expect(find.text('Hardware Configuration'), findsOneWidget);
      expect(find.text('Alias Name'), findsOneWidget);
    });

    testWidgets('the configure button is big enough to hit', (tester) async {
      await open(tester);

      final size = tester.getSize(find.byTooltip('Configure'));
      expect(size.width, greaterThanOrEqualTo(40));
      expect(size.height, greaterThanOrEqualTo(40));
    });
  });
}
