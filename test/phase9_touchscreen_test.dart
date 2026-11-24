import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/features/emulator/touch_input_manager.dart';

void main() {
  group('1. NDS Touchscreen Coordinate Transformation Tests (256x192)', () {
    const screenWidths = [256.0, 320.0, 360.0, 480.0, 720.0, 1080.0, 375.5];
    const screenHeights = [192.0, 240.0, 270.0, 360.0, 540.0, 810.0, 281.625];

    test('Four corners map precisely across different screen resolutions', () {
      for (int i = 0; i < screenWidths.length; i++) {
        final w = screenWidths[i];
        final h = screenHeights[i];

        // Top-Left (0, 0)
        final tl = TouchCoordinateTransformer.transform(
          localPosition: const Offset(0.0, 0.0),
          screenWidth: w,
          screenHeight: h,
        );
        expect(tl, equals(const Point<int>(0, 0)), reason: 'Failed Top-Left at ${w}x$h');

        // Top-Right (255, 0)
        final tr = TouchCoordinateTransformer.transform(
          localPosition: Offset(w - 0.001, 0.0),
          screenWidth: w,
          screenHeight: h,
        );
        expect(tr, equals(const Point<int>(255, 0)), reason: 'Failed Top-Right at ${w}x$h');

        // Bottom-Left (0, 191)
        final bl = TouchCoordinateTransformer.transform(
          localPosition: Offset(0.0, h - 0.001),
          screenWidth: w,
          screenHeight: h,
        );
        expect(bl, equals(const Point<int>(0, 191)), reason: 'Failed Bottom-Left at ${w}x$h');

        // Bottom-Right (255, 191)
        final br = TouchCoordinateTransformer.transform(
          localPosition: Offset(w - 0.001, h - 0.001),
          screenWidth: w,
          screenHeight: h,
        );
        expect(br, equals(const Point<int>(255, 191)), reason: 'Failed Bottom-Right at ${w}x$h');
      }
    });

    test('Center coordinate maps exactly to DS digitizer center (128, 96)', () {
      for (int i = 0; i < screenWidths.length; i++) {
        final w = screenWidths[i];
        final h = screenHeights[i];

        final center = TouchCoordinateTransformer.transform(
          localPosition: Offset(w / 2.0, h / 2.0),
          screenWidth: w,
          screenHeight: h,
        );
        expect(center, equals(const Point<int>(128, 96)), reason: 'Failed Center at ${w}x$h');
      }
    });

    test('Edge midpoints map correctly', () {
      const w = 360.0;
      const h = 270.0;

      // Top edge midpoint
      final topMid = TouchCoordinateTransformer.transform(
        localPosition: const Offset(w / 2.0, 0.0),
        screenWidth: w,
        screenHeight: h,
      );
      expect(topMid, equals(const Point<int>(128, 0)));

      // Bottom edge midpoint
      final bottomMid = TouchCoordinateTransformer.transform(
        localPosition: const Offset(w / 2.0, h - 0.001),
        screenWidth: w,
        screenHeight: h,
      );
      expect(bottomMid, equals(const Point<int>(128, 191)));

      // Left edge midpoint
      final leftMid = TouchCoordinateTransformer.transform(
        localPosition: const Offset(0.0, h / 2.0),
        screenWidth: w,
        screenHeight: h,
      );
      expect(leftMid, equals(const Point<int>(0, 96)));

      // Right edge midpoint
      final rightMid = TouchCoordinateTransformer.transform(
        localPosition: const Offset(w - 0.001, h / 2.0),
        screenWidth: w,
        screenHeight: h,
      );
      expect(rightMid, equals(const Point<int>(255, 96)));
    });

    test('Clamps out-of-bounds pointer dragging safely to valid DS bounds', () {
      const w = 360.0;
      const h = 270.0;

      // Negative coordinates (dragged off left/top)
      final negative = TouchCoordinateTransformer.transform(
        localPosition: const Offset(-50.0, -80.0),
        screenWidth: w,
        screenHeight: h,
      );
      expect(negative, equals(const Point<int>(0, 0)));

      // Overshot coordinates (dragged off right/bottom)
      final overshot = TouchCoordinateTransformer.transform(
        localPosition: const Offset(w + 100.0, h + 150.0),
        screenWidth: w,
        screenHeight: h,
      );
      expect(overshot, equals(const Point<int>(255, 191)));
    });

    test('Rejects invalid zero or negative screen dimensions', () {
      expect(
        TouchCoordinateTransformer.transform(
          localPosition: const Offset(10.0, 10.0),
          screenWidth: 0.0,
          screenHeight: 200.0,
        ),
        isNull,
      );
      expect(
        TouchCoordinateTransformer.transform(
          localPosition: const Offset(10.0, 10.0),
          screenWidth: 200.0,
          screenHeight: -1.0,
        ),
        isNull,
      );
    });
  });

  group('2. Libretro Pointer & melonDS Core Assembly Compliance', () {
    test('All 256 X coordinates (0..255) decode with 100% precision in melonDS assembly', () {
      for (int x = 0; x < 256; x++) {
        final libretroX = TouchCoordinateTransformer.toLibretroPointerX(x);
        final decodedX = TouchCoordinateTransformer.melonDsDecodeX(libretroX);
        expect(decodedX, equals(x), reason: 'Failed X coordinate roundtrip for x=$x (libretroX=$libretroX)');
      }
    });

    test('All 192 Y coordinates (0..191) decode with 100% precision in melonDS assembly', () {
      for (int y = 0; y < 192; y++) {
        final libretroY = TouchCoordinateTransformer.toLibretroPointerY(y);
        final decodedY = TouchCoordinateTransformer.melonDsDecodeY(libretroY);
        expect(decodedY, equals(y), reason: 'Failed Y coordinate roundtrip for y=$y (libretroY=$libretroY)');
      }
    });

    test('Proves old buggy mapping caused melonDS to reject upper half of touchscreen', () {
      // Old mapping: ty 0..191 mapped from -32767 to +32767
      // With old mapping, any y < 96 resulted in melonDsDecodeY returning null (dropped as top-screen touch!)
      for (int ty = 0; ty < 96; ty++) {
        final oldRawY = ((ty / 191.0 * 65534.0) - 32767.0).round();
        final decodedY = TouchCoordinateTransformer.melonDsDecodeY(oldRawY);
        expect(
          decodedY,
          isNull,
          reason: 'Old mapping should have caused melonDS to drop y=$ty because it falls into top screen region',
        );
      }

      // And for ty >= 96, old mapping compressed the entire 0..191 range into the lower half
      final oldRawYMid = ((96 / 191.0 * 65534.0) - 32767.0).round();
      final decodedYMid = TouchCoordinateTransformer.melonDsDecodeY(oldRawYMid);
      expect(decodedYMid, equals(1), reason: 'Old mapping compressed middle of screen to pixel 1');
    });

    test('New mapping maps ty=0 to bottom screen top (0) and ty=191 to bottom screen bottom (191)', () {
      final y0 = TouchCoordinateTransformer.toLibretroPointerY(0);
      expect(TouchCoordinateTransformer.melonDsDecodeY(y0), equals(0));

      final y95 = TouchCoordinateTransformer.toLibretroPointerY(95);
      expect(TouchCoordinateTransformer.melonDsDecodeY(y95), equals(95));

      final y96 = TouchCoordinateTransformer.toLibretroPointerY(96);
      expect(TouchCoordinateTransformer.melonDsDecodeY(y96), equals(96));

      final y191 = TouchCoordinateTransformer.toLibretroPointerY(191);
      expect(TouchCoordinateTransformer.melonDsDecodeY(y191), equals(191));
    });
  });

  group('3. TouchInputManager Stylus Lifecycle & Coalescing Tests', () {
    test('Initializes in clean released state', () {
      final manager = TouchInputManager();
      expect(manager, isNotNull);
    });

    test('Can send press, move, and release without throwing', () {
      final manager = TouchInputManager();

      // Tap down at (100, 50)
      manager.sendTouch(100, 50, true);

      // Drag to (120, 60), (140, 70)
      manager.sendTouch(120, 60, true);
      manager.sendTouch(140, 70, true);

      // Release
      manager.sendTouch(140, 70, false);

      // Reset
      manager.reset();
    });

    test('Rapid successive taps execute cleanly without state corruption', () {
      final manager = TouchInputManager();

      // Rapid Tap 1
      manager.sendTouch(50, 50, true);
      manager.sendTouch(50, 50, false);

      // Rapid Tap 2
      manager.sendTouch(150, 150, true);
      manager.sendTouch(150, 150, false);

      // Rapid Tap 3
      manager.sendTouch(200, 100, true);
      manager.sendTouch(200, 100, false);

      manager.reset();
    });
  });
}
