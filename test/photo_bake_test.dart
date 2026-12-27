import 'dart:io';
import 'dart:ui';

import 'package:anonimcam/features/camera/data/photo_processing.dart';
import 'package:anonimcam/features/camera/domain/face_tracker.dart';
import 'package:anonimcam/features/camera/domain/photo_face_merger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory dir;
  late String src;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('anonimcam_test');
    // Desenli (yüksek frekanslı) 240x320 görüntü: kırmızı/mavi satranç + gradyan.
    final im = img.Image(width: 240, height: 320);
    for (final p in im) {
      final check = ((p.x ~/ 8) + (p.y ~/ 8)) % 2 == 0;
      p.r = check ? 230 : 20;
      p.g = p.y * 255 ~/ 320;
      p.b = check ? 20 : 230;
    }
    src = '${dir.path}/src.jpg';
    File(src).writeAsBytesSync(img.encodeJpg(im, quality: 95));
  });

  tearDown(() => dir.deleteSync(recursive: true));

  img.Image bake(int effect, {double intensity = 0.7}) {
    final out = '${dir.path}/out$effect.jpg';
    final res = bakeEffects(BakeRequest(
      path: src,
      outPath: out,
      rects: const [0.25, 0.25, 0.75, 0.75],
      effect: effect,
      intensity: intensity,
    ));
    expect(res.regionCount, 1);
    expect(File('$out.part').existsSync(), isFalse);
    return img.decodeJpg(File(out).readAsBytesSync())!;
  }

  double variance(img.Image im, int x0, int y0, int x1, int y1) {
    final vals = <double>[];
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        vals.add(im.getPixel(x, y).r.toDouble());
      }
    }
    final mean = vals.reduce((a, b) => a + b) / vals.length;
    return vals.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
        vals.length;
  }

  test('Siyah kutu bölgeyi neredeyse tamamen karartır, dışına dokunmaz', () {
    final out = bake(2);
    final inside = out.getPixel(120, 160);
    expect(inside.r + inside.g + inside.b, lessThan(60));
    final outside = out.getPixel(5, 5);
    expect(outside.r + outside.g + outside.b, greaterThan(60));
  });

  test('Bulanık ve mozaik bölge detayını (varyansı) yok eder', () {
    final original = img.decodeJpg(File(src).readAsBytesSync())!;
    final v0 = variance(original, 70, 90, 170, 230);
    expect(v0, greaterThan(5000));
    for (final e in [0, 1]) {
      final out = bake(e);
      expect(variance(out, 70, 90, 170, 230), lessThan(v0 * 0.2),
          reason: 'efekt $e');
      // Bölge dışı bozulmamalı.
      expect(variance(out, 0, 0, 40, 40), greaterThan(1000));
    }
  });

  test('Maske bölgeyi koyu yüzeyle örter ve EXIF taşımaz', () {
    final out = bake(3);
    final corner = out.getPixel(70, 90);
    expect(corner.r + corner.g + corner.b, lessThan(120));
    expect(out.exif.isEmpty, isTrue);
  });

  test('Tespit görüntüsü: NV21 / BGRA boyutları doğru ve çift', () {
    final a = prepareDetectionImage(
        PrepareRequest(path: src, maxSide: 100, nv21: true));
    expect(a.width % 2, 0);
    expect(a.height % 2, 0);
    expect(a.bytes.length, a.width * a.height * 3 ~/ 2);
    final b = prepareDetectionImage(
        PrepareRequest(path: src, maxSide: 100, nv21: false));
    expect(b.bytes.length, b.width * b.height * 4);
  });

  group('PhotoFaceMerger', () {
    const face = Rect.fromLTWH(0.3, 0.3, 0.2, 0.2);

    test('Dokunularak görünür bırakılan yüz atlanır, diğerleri gizlenir', () {
      const other = Rect.fromLTWH(0.6, 0.5, 0.2, 0.2);
      final regions = PhotoFaceMerger.regionsToAnonymize(
        stillFaces: const [face, other],
        locked: const [
          TrackedFace(id: 1, rect: face, isStale: false),
          TrackedFace(id: 2, rect: other, isStale: false),
        ],
        disabledIds: {1},
        isFrontCamera: false,
      );
      expect(regions, [other]);
    });

    test('Fotoğrafta bulunamayan canlı yüz yine de gizlenir', () {
      final regions = PhotoFaceMerger.regionsToAnonymize(
        stillFaces: const [],
        locked: const [TrackedFace(id: 1, rect: face, isStale: true)],
        disabledIds: {},
        isFrontCamera: false,
      );
      expect(regions, [face]);
    });

    test('Yeni (canlıda olmayan) yüz varsayılan olarak gizlenir', () {
      final regions = PhotoFaceMerger.regionsToAnonymize(
        stillFaces: const [face],
        locked: const [],
        disabledIds: {},
        isFrontCamera: false,
      );
      expect(regions, [face]);
    });

    test('Ön kamera: aynalı canlı konum fotoğraftaki yüzle eşleşir', () {
      const live = Rect.fromLTWH(0.1, 0.3, 0.2, 0.2); // önizleme (aynalı)
      const still = Rect.fromLTWH(0.7, 0.3, 0.2, 0.2); // aynasız fotoğraf
      final regions = PhotoFaceMerger.regionsToAnonymize(
        stillFaces: const [still],
        locked: const [TrackedFace(id: 7, rect: live, isStale: false)],
        disabledIds: {7},
        isFrontCamera: true,
      );
      expect(regions, isEmpty);
    });
  });
}
