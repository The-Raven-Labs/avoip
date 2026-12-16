import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:authenticav/logic/app_state.dart';
import 'package:authenticav/models/device_model.dart';
import 'package:authenticav/modules/operate_module.dart';
import 'package:authenticav/widgets/device_preview.dart';

// A real 4x4 JPEG so responses decode like controller frames.
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAABKADAAQAAAABAAAABAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgABAAEAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYGCAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQAAf/aAAwDAQACEQMRAD8A+L6KKK/lM/38P//Z',
);

class _RealHttp extends HttpOverrides {}

Device _device(
  String id,
  String name,
  DeviceType type,
  String location, {
  DeviceStatus status = DeviceStatus.online,
  String? previewUrl,
}) => Device(
  id: id,
  name: name,
  ip: '169.254.${id.hashCode.abs() % 250}.${id.length}',
  type: type,
  status: status,
  location: location,
  previewUrl: previewUrl,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final state = AppState.instance;

  tearDown(() {
    state.sources.clear();
    state.destinationsByLocation.clear();
    state.activeRoutes.clear();
  });

  // [rooms] rooms of [perRoom] screens: "Room 1" holds "Screen 1-0" ...
  void addDisplays(int rooms, int perRoom) {
    for (var r = 1; r <= rooms; r++) {
      state.destinationsByLocation['Room $r'] = [
        for (var i = 0; i < perRoom; i++)
          _device('RX$r-$i', 'Screen $r-$i', DeviceType.rx, 'Room $r'),
      ];
    }
  }

  Future<void> show(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 1400);
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OperateModule())),
    );
  }

  // Only inside the scrolling list, not the search box that may hold the same
  // words.
  Finder inList(Finder finder) =>
      find.descendant(of: find.byType(CustomScrollView), matching: finder);

  int builtScreens() =>
      inList(find.textContaining('Screen ')).evaluate().length;

  group('Operate with many screens', () {
    testWidgets(
      'builds only the tiles near the screen, and can reach them all',
      (tester) async {
        addDisplays(1, 300);
        await show(tester);

        final built = builtScreens();
        expect(built, greaterThan(0));
        expect(
          built,
          lessThan(120),
          reason: '300 screens must not all be built',
        );

        await tester.dragUntilVisible(
          find.text('Screen 1-299'),
          find.byType(CustomScrollView),
          const Offset(0, -1000),
          maxIteration: 200,
        );
        expect(find.text('Screen 1-299'), findsOneWidget);
      },
    );

    testWidgets('a big site starts collapsed; a tap opens a room', (
      tester,
    ) async {
      addDisplays(6, 20); // 120 screens in 6 rooms
      await show(tester);

      expect(find.text('Room 1'), findsOneWidget);
      expect(find.text('Room 6'), findsOneWidget);
      expect(find.text('20 screens'), findsNWidgets(6));
      expect(builtScreens(), 0);

      await tester.tap(find.text('Room 1'));
      await tester.pump();
      expect(find.text('Screen 1-0'), findsOneWidget);
      expect(find.text('Screen 2-0'), findsNothing);
    });

    testWidgets('a small site shows its screens straight away', (tester) async {
      addDisplays(2, 5);
      await show(tester);
      expect(builtScreens(), 10);
    });

    testWidgets('search opens the rooms that match and counts them', (
      tester,
    ) async {
      addDisplays(6, 20);
      await show(tester);

      await tester.enterText(find.byType(TextField), 'Screen 3-7');
      await tester.pump();
      expect(inList(find.text('Screen 3-7')), findsOneWidget);
      expect(builtScreens(), 1);
      expect(find.text('1 of 20'), findsOneWidget);
      expect(find.text('Room 1'), findsNothing);

      await tester.enterText(find.byType(TextField), 'no such screen');
      await tester.pump();
      expect(find.text('Nothing matches.'), findsOneWidget);

      await tester.tap(find.text('Clear search and filters'));
      await tester.pump();
      expect(find.text('Room 1'), findsOneWidget);
      expect(find.text('Room 6'), findsOneWidget);
    });

    testWidgets('filters by offline and by screens with no source', (
      tester,
    ) async {
      final room = <Device>[];
      for (var i = 0; i < 100; i++) {
        room.add(
          _device(
            'RX$i',
            'Screen $i',
            DeviceType.rx,
            'Hall',
            status: i % 10 == 0 ? DeviceStatus.offline : DeviceStatus.online,
          ),
        );
      }
      state.destinationsByLocation['Hall'] = room;
      state.sources.add(_device('TX1', 'Source A', DeviceType.tx, 'Rack'));
      for (var i = 0; i < 30; i++) {
        state.activeRoutes['RX$i'] = 'TX1';
      }
      await show(tester);

      // The toolbar says how the site is doing without opening anything.
      expect(find.text('90 online · 10 offline'), findsOneWidget);

      Future<void> choose(String label) async {
        await tester.tap(find.byTooltip('Filter'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      // The sheet lists each choice with how many it would show.
      await tester.tap(find.byTooltip('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('100'), findsOneWidget);
      expect(find.text('90'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('70'), findsOneWidget);
      await tester.tap(find.text('Offline'));
      await tester.pumpAndSettle();
      expect(builtScreens(), 10);
      expect(find.text('10 of 100'), findsOneWidget);

      await choose('No source');
      // Screens 0-29 show Source A; the 70 others show nothing.
      expect(find.text('70 of 100'), findsOneWidget);
      expect(inList(find.text('Screen 0')), findsNothing);
      expect(inList(find.text('Screen 30')), findsOneWidget);

      await choose('All');
      expect(find.text('10 of 100'), findsNothing);
    });

    testWidgets('search finds a screen by the source it shows', (tester) async {
      addDisplays(1, 40);
      state.sources.add(_device('TX1', 'Stage Camera', DeviceType.tx, 'Rack'));
      state.activeRoutes['RX1-5'] = 'TX1';
      await show(tester);

      await tester.enterText(find.byType(TextField), 'stage cam');
      await tester.pump();
      expect(find.text('Screen 1-5'), findsOneWidget);
      expect(builtScreens(), 1);
    });

    testWidgets('150 sources are lazy and searchable', (tester) async {
      addDisplays(1, 3);
      for (var i = 0; i < 150; i++) {
        state.sources.add(_device('TX$i', 'Cam $i', DeviceType.tx, 'Rack'));
      }
      state.activeRoutes['RX1-0'] = 'TX7';
      await show(tester);

      await tester.tap(find.text('Sources'));
      await tester.pump();
      final built = inList(find.textContaining('Cam ')).evaluate().length;
      expect(built, greaterThan(0));
      expect(built, lessThan(80));
      await tester.tap(find.byTooltip('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('Not in use'), findsOneWidget);
      expect(find.text('149'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Cam 149');
      await tester.pump();
      expect(inList(find.text('Cam 149')), findsOneWidget);
      expect(inList(find.textContaining('Cam ')).evaluate().length, 1);
    });
  });

  group('Preview polling at scale', () {
    test('slows down as more previews are built, within limits', () {
      expect(previewPollInterval(1), const Duration(seconds: 1));
      expect(previewPollInterval(10), const Duration(seconds: 1));
      expect(previewPollInterval(40), const Duration(seconds: 4));
      expect(previewPollInterval(500), const Duration(seconds: 5));
    });

    testWidgets('never has more than 6 frame requests in flight', (
      tester,
    ) async {
      HttpOverrides.global = _RealHttp();
      var running = 0;
      var peak = 0;
      final paths = <String>{};
      late HttpServer server;

      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          paths.add(req.uri.path);
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 250));
          req.response.headers.contentType = ContentType('image', 'jpeg');
          req.response.add(_jpeg);
          await req.response.close();
          running--;
        });
        final base = 'http://127.0.0.1:${server.port}';
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1600, 1200);
        await tester.pumpWidget(
          MaterialApp(
            home: Wrap(
              children: [
                for (var i = 0; i < 20; i++)
                  SizedBox(
                    width: 100,
                    height: 56,
                    child: PolledPreview(url: '$base/p$i.jpg'),
                  ),
              ],
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 3000));
      });
      addTearDown(tester.view.reset);

      expect(peak, greaterThan(0));
      expect(peak, lessThanOrEqualTo(6));
      // The ones that had to wait still got their turn.
      expect(paths.length, 20);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => server.close(force: true));
    });
  });
}
