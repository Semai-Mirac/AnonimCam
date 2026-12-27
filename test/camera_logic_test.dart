import 'dart:ui';

import 'package:anonimcam/features/camera/domain/coordinate_translator.dart';
import 'package:anonimcam/features/camera/domain/face_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CoordinateTranslator', () {
    test('Android arka kamera (rotation 90): dik boyut ve normalize', () {
      const t = CoordinateTranslator(
        rawSize: Size(1280, 720),
        rotationDegrees: 90,
        isFrontCamera: false,
      );
      expect(t.uprightSize, const Size(720, 1280));
      final r = t.toNormalized(const Rect.fromLTWH(72, 128, 144, 256));
      expect(r.left, closeTo(0.1, 1e-9));
      expect(r.top, closeTo(0.1, 1e-9));
      expect(r.right, closeTo(0.3, 1e-9));
      expect(r.bottom, closeTo(0.3, 1e-9));
    });

    test('Ön kamera X ekseni aynalanır', () {
      const t = CoordinateTranslator(
        rawSize: Size(1280, 720),
        rotationDegrees: 270,
        isFrontCamera: true,
      );
      final r = t.toNormalized(const Rect.fromLTWH(72, 128, 144, 256));
      expect(r.left, closeTo(0.7, 1e-9));
      expect(r.right, closeTo(0.9, 1e-9));
      expect(r.top, closeTo(0.1, 1e-9));
    });

    test('iOS dik kare → rotation 0', () {
      expect(
        CoordinateTranslator.resolveRotation(
            sensorOrientation: 90, rawSize: const Size(720, 1280), isIOS: true),
        0,
      );
      expect(
        CoordinateTranslator.resolveRotation(
            sensorOrientation: 90, rawSize: const Size(1280, 720), isIOS: false),
        90,
      );
    });
  });

  group('FaceTracker', () {
    const base = Rect.fromLTWH(0.4, 0.4, 0.2, 0.2);

    test('Kutu her yönden %13 genişler', () {
      final t = FaceTracker();
      final out = t.update([const RawFace(base, 1)], 0).single;
      expect(out.rect.left, closeTo(0.4 - 0.026, 1e-9));
      expect(out.rect.right, closeTo(0.6 + 0.026, 1e-9));
    });

    test('Yüz kaybolunca 200 ms tamponda kalır, sonra düşer', () {
      final t = FaceTracker();
      t.update([const RawFace(base, 1)], 0);
      final during = t.update([], 150);
      expect(during.single.isStale, isTrue);
      expect(t.update([], 250), isEmpty);
    });

    test('Konum EMA ile yumuşatılır', () {
      final t = FaceTracker();
      t.update([const RawFace(base, 1)], 0);
      final moved = base.shift(const Offset(0.1, 0));
      final out = t.update([RawFace(moved, 1)], 60).single;
      final target = moved.left - 0.026;
      final start = base.left - 0.026;
      expect(out.rect.left, greaterThan(start));
      expect(out.rect.left, lessThan(target));
    });

    test('ML Kit yeni ID verirse kayıp izin kimliği korunur', () {
      final t = FaceTracker();
      t.update([const RawFace(base, 5)], 0);
      final out = t.update([const RawFace(base, 9)], 80);
      expect(out.length, 1);
      expect(out.single.id, 5);
    });

    test('Farklı kişiler ayrı kimlik alır', () {
      final t = FaceTracker();
      final out = t.update([
        const RawFace(Rect.fromLTWH(0.1, 0.1, 0.2, 0.2), 1),
        const RawFace(Rect.fromLTWH(0.6, 0.5, 0.2, 0.2), 2),
      ], 0);
      expect(out.map((f) => f.id).toSet(), {1, 2});
    });

    test('Hız vektörü ile ara karede doğrusal ileri tahminleme çalışır', () {
      final t = FaceTracker(predictionLeadMs: 28);
      t.update([const RawFace(Rect.fromLTWH(0.2, 0.4, 0.2, 0.2), 1)], 0);
      final afterMove = t
          .update([const RawFace(Rect.fromLTWH(0.3, 0.4, 0.2, 0.2), 1)], 50)
          .single;
      // Tespit gelmeyen ara karede (t=90 ms) kutu hareket yönünde (+X) kaymaya devam etmeli
      final extrapolated = t.update([], 90).single;
      expect(extrapolated.isStale, isTrue);
      expect(extrapolated.rect.left, greaterThan(afterMove.rect.left));
    });
  });
}
