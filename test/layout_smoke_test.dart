import 'package:authenticav/logic/app_state.dart';
import 'package:authenticav/models/device_model.dart';
import 'package:authenticav/modules/configuration_module.dart';
import 'package:authenticav/modules/help_module.dart';
import 'package:authenticav/modules/operate_module.dart';
import 'package:authenticav/modules/snapshots_module.dart';
import 'package:authenticav/modules/users_module.dart';
import 'package:authenticav/modules/utilities_module.dart';
import 'package:authenticav/screens/login_screen.dart';
import 'package:authenticav/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every main screen (Discovery needs the sqflite plugin, so it is not here), on small and large phones with the largest text the
/// app allows (1.3x), with devices present. A layout that runs off the edge
/// throws here (the test font is wider than a real one, so this is strict).
/// Known layout bugs, listed so they stay visible. Remove an entry when fixed.
/// operate/small phone: overflows by 44px (the Operate screen is being reworked).
const _knownOverflow = <String>{};

void main() {
  final screens = <String, Widget Function()>{
    'login': () => const LoginScreen(),
    'operate': () => const OperateModule(),
    'configuration': () => const ConfigurationModule(),
    'utilities': () => const UtilitiesModule(),
    'snapshots': () => const SnapshotsModule(showAppBar: true),
    'users': () => const UsersModule(),
    'help': () => const HelpModule(),
  };
  const sizes = {
    'small phone': Size(320, 568),
    'phone': Size(375, 700),
    'tablet': Size(768, 1024),
  };

  final tx = Device(
    id: 'aabbcc000001',
    name: 'Auth-VTX-1_447CAC010015',
    ip: '192.168.1.10',
    type: DeviceType.tx,
    status: DeviceStatus.online,
    location: 'Unassigned',
  );
  final rx = Device(
    id: 'aabbcc000002',
    name: 'Auth-VRX-1_447CAC020000 in the main boardroom',
    ip: '192.168.1.20',
    type: DeviceType.rx,
    status: DeviceStatus.online,
    location: 'Unassigned',
  );

  setUp(() {
    AppState.instance.sources
      ..clear()
      ..add(tx);
    AppState.instance.destinationsByLocation
      ..clear()
      ..['Unassigned'] = [rx];
  });

  tearDown(() {
    AppState.instance.sources.clear();
    AppState.instance.destinationsByLocation.clear();
  });

  for (final screen in screens.entries) {
    for (final size in sizes.entries) {
      testWidgets(
        '${screen.key} fits a ${size.key} at 1.3x text',
        skip: _knownOverflow.contains('${screen.key}/${size.key}'),
        (tester) async {
          tester.view.physicalSize = size.value;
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
              home: Scaffold(body: screen.value()),
            ),
          );
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }

          final problems = <Object>[];
          // DETAIL=1 leaves the exception for the framework to print in full.
          if (!const bool.fromEnvironment('DETAIL')) {
            Object? e;
            while ((e = tester.takeException()) != null) {
              problems.add(e!);
            }
          }
          // Take the screen down so its timers stop.
          await tester.pumpWidget(const SizedBox());
          expect(problems, isEmpty, reason: problems.join('\n---\n'));
        },
      );
    }
  }
}
