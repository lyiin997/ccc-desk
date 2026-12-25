import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/mobile/widgets/ccc_display_row.dart';
import 'package:flutter_hbb/models/ccc_mobile_strip.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
}

Display _display(double x, double y, int w, int h) => Display()
  ..x = x
  ..y = y
  ..width = w
  ..height = h;

/// A [w] x [h] image filled with [color].
ui.Image _solid(int w, int h, Color color) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = color);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(w, h);
  picture.dispose();
  return image;
}

/// Paints [painter] on a transparent [w] x [h] surface and returns the pixels.
Future<Uint8List> _render(CustomPainter painter, int w, int h) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), Size(w.toDouble(), h.toDouble()));
  final picture = recorder.endRecording();
  final image = picture.toImageSync(w, h);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

List<int> _pixel(Uint8List rgba, int w, int x, int y) =>
    rgba.sublist((y * w + x) * 4, (y * w + x) * 4 + 4);

const _red = [255, 0, 0, 255];
const _blue = [0, 0, 255, 255];
const _none = [0, 0, 0, 0];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('cccStripTiles', () {
    test('two monitors side by side', () {
      final tiles = cccStripTiles(
          [_display(0, 0, 1920, 1080), _display(1920, 0, 1920, 1080)],
          useDisplayScale: false);
      expect(tiles.map((t) => t.display), [0, 1]);
      expect(tiles[0].offset, Offset.zero);
      expect(tiles[1].offset, const Offset(1920, 0));
      expect(tiles.map((t) => t.scale), [1.0, 1.0]);
    });

    test('a monitor to the left of and above the main one', () {
      // The main monitor is at 0,0; the second sits to its left and higher.
      final tiles = cccStripTiles(
          [_display(0, 0, 1920, 1080), _display(-1280, -200, 1280, 1024)],
          useDisplayScale: false);
      expect(tiles[0].offset, const Offset(1280, 200));
      expect(tiles[1].offset, Offset.zero);
    });

    test('a Linux peer has its images scaled down', () {
      final scaled = _display(0, 0, 3840, 2160);
      // `_scale` is private; go through the same path the session uses.
      final tiles = cccStripTiles([scaled, _display(1920, 0, 1920, 1080)],
          useDisplayScale: true);
      expect(tiles[0].scale, 1.0 / scaled.scale);
      expect(tiles[1].scale, 1.0);
    });

    test('no monitors, no tiles', () {
      expect(cccStripTiles([], useDisplayScale: false), isEmpty);
    });
  });

  group('CccStripImages', () {
    test('keeps its own handle and lets go of the old image', () {
      final strip = CccStripImages();
      final first = _solid(2, 2, Colors.red);
      strip.put(0, first);
      // The caller may dispose its handle at once, as ImageModel does later.
      first.dispose();
      expect(strip[0]!.debugDisposed, isFalse);
      expect(strip[0]!.width, 2);

      final kept = strip[0]!;
      final second = _solid(4, 2, Colors.blue);
      strip.put(0, second);
      second.dispose();
      expect(kept.debugDisposed, isTrue);
      expect(strip[0]!.width, 4);
      expect(strip.length, 1);

      final last = strip[0]!;
      strip.clear();
      expect(strip.isEmpty, isTrue);
      expect(last.debugDisposed, isTrue);
    });
  });

  group('CccStripPainter', () {
    late CccStripImages strip;
    setUp(() {
      strip = CccStripImages();
      for (final (i, color) in [
        (0, const Color(0xFFFF0000)),
        (1, const Color(0xFF0000FF))
      ]) {
        final image = _solid(4, 2, color);
        strip.put(i, image);
        image.dispose();
      }
    });
    tearDown(() => strip.clear());

    final tiles = cccStripTiles([_display(0, 0, 4, 2), _display(4, 0, 4, 2)],
        useDisplayScale: false);

    test('each monitor lands in its own place', () async {
      const w = 10, h = 4;
      final rgba = await _render(
          CccStripPainter(images: strip, tiles: tiles, x: 1, y: 1, scale: 1),
          w,
          h);
      expect(_pixel(rgba, w, 0, 0), _none);
      expect(_pixel(rgba, w, 1, 1), _red);
      expect(_pixel(rgba, w, 4, 2), _red);
      expect(_pixel(rgba, w, 5, 1), _blue);
      expect(_pixel(rgba, w, 8, 2), _blue);
      expect(_pixel(rgba, w, 9, 1), _none);
      expect(_pixel(rgba, w, 5, 3), _none);
    });

    test('zoomed in, the second monitor moves away with the first', () async {
      const w = 20, h = 6;
      final rgba = await _render(
          CccStripPainter(images: strip, tiles: tiles, x: 2, y: 0, scale: 2),
          w,
          h);
      expect(_pixel(rgba, w, 0, 1), _none);
      // Red covers x 2..9, blue x 10..17, both 4 pixels high.
      expect(_pixel(rgba, w, 3, 1), _red);
      expect(_pixel(rgba, w, 8, 2), _red);
      expect(_pixel(rgba, w, 11, 1), _blue);
      expect(_pixel(rgba, w, 16, 2), _blue);
      expect(_pixel(rgba, w, 19, 1), _none);
      expect(_pixel(rgba, w, 11, 5), _none);
    });

    test('a monitor without a picture yet is left empty', () async {
      const w = 10, h = 4;
      final onlySecond = CccStripImages();
      final image = _solid(4, 2, const Color(0xFF0000FF));
      onlySecond.put(1, image);
      image.dispose();
      final rgba = await _render(
          CccStripPainter(
              images: onlySecond, tiles: tiles, x: 0, y: 0, scale: 1),
          w,
          h);
      expect(_pixel(rgba, w, 1, 1), _none);
      expect(_pixel(rgba, w, 5, 1), _blue);
      onlySecond.clear();
    });
  });

  group('cccStripShown', () {
    PeerInfo peer(int current, int count) {
      final pi = PeerInfo()..currentDisplay = current;
      pi.displays.value = [
        for (var i = 0; i < count; i++) _display(1920.0 * i, 0, 1920, 1080)
      ];
      return pi;
    }

    test('only for all monitors of a computer that has several', () {
      expect(cccStripShown(peer(kAllDisplayValue, 2)), isTrue);
      expect(cccStripShown(peer(kAllDisplayValue, 1)), isFalse);
      expect(cccStripShown(peer(0, 2)), isFalse);
      expect(cccStripShown(peer(1, 3)), isFalse);
    });
  });

  group('CccDisplayRow', () {
    setUpAll(() {
      isTest = true;
      platformFFI.setBindingForTesting(_Binding());
    });

    Future<List<int>> pump(WidgetTester tester, int count, int current) async {
      final picked = <int>[];
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: CccDisplayRow(
                  count: count, current: current, onPick: picked.add))));
      return picked;
    }

    Color? background(WidgetTester tester, int display) {
      final ink = tester.widget<Ink>(find.descendant(
          of: find.byKey(ValueKey('ccc-display-$display')),
          matching: find.byType(Ink)));
      return (ink.decoration as BoxDecoration).color;
    }

    testWidgets('one button per monitor and one for all of them',
        (tester) async {
      final picked = await pump(tester, 3, 0);
      expect(find.text('All monitors'), findsOneWidget);
      for (final n in ['1', '2', '3']) {
        expect(find.text(n), findsOneWidget);
      }
      expect(find.text('4'), findsNothing);

      await tester.tap(find.text('All monitors'));
      await tester.tap(find.text('3'));
      expect(picked, [kAllDisplayValue, 2]);
    });

    testWidgets('the monitor shown now is the highlighted one', (tester) async {
      await pump(tester, 2, 1);
      expect(background(tester, 1), isNotNull);
      expect(background(tester, 0), isNull);
      expect(background(tester, kAllDisplayValue), isNull);

      await pump(tester, 2, kAllDisplayValue);
      expect(background(tester, kAllDisplayValue), isNotNull);
      expect(background(tester, 0), isNull);
      expect(background(tester, 1), isNull);
    });

    testWidgets('fits a narrow phone without overflowing', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pump(tester, 6, kAllDisplayValue);
      expect(tester.takeException(), isNull);
      expect(find.text('6'), findsOneWidget);
    });
  });
}
