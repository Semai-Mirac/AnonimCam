import 'dart:ui';

import 'face_tracker.dart';

/// Çekim anında kilitlenen canlı yüzler ile çekilen fotoğraftaki yüksek
/// doğruluklu tespiti birleştirir; anonimleştirilecek bölgeleri verir.
abstract final class PhotoFaceMerger {
  static const double matchIou = 0.25;

  /// [stillFaces]: fotoğrafta tespit edilen (genişletilmiş, normalize) yüzler.
  /// [locked]: çekim anında kilitlenen canlı yüzler (önizleme uzayı, genişletilmiş).
  /// [disabledIds]: anonimleştirmesi kapatılan (yüzü görünür kalacak) Tracking ID'ler.
  static List<Rect> regionsToAnonymize({
    required List<Rect> stillFaces,
    required List<TrackedFace> locked,
    required Set<int> disabledIds,
    required bool isFrontCamera,
  }) {
    // Ön kamerada kaydedilen fotoğraf aynalı mı değil mi: IoU skoru yüksek olanı seç.
    var flip = isFrontCamera;
    if (isFrontCamera && stillFaces.isNotEmpty && locked.isNotEmpty) {
      final a = _score(stillFaces, locked, true);
      final b = _score(stillFaces, locked, false);
      flip = a >= b;
    }

    Rect map(Rect r) =>
        flip ? Rect.fromLTRB(1 - r.right, r.top, 1 - r.left, r.bottom) : r;

    final result = <Rect>[];
    final matchedLocked = <int>{};

    for (final s in stillFaces) {
      TrackedFace? best;
      var bestIou = matchIou;
      for (final l in locked) {
        final v = FaceTracker.iou(s, map(l.rect));
        if (v > bestIou) {
          bestIou = v;
          best = l;
        }
      }
      if (best != null) matchedLocked.add(best.id);
      if (best != null && disabledIds.contains(best.id)) continue; // görünür kalsın
      result.add(s);
    }

    // Fotoğrafta bulunamayan ama canlıda anonimleştirilen yüzler: yine de gizle.
    for (final l in locked) {
      if (matchedLocked.contains(l.id) || disabledIds.contains(l.id)) continue;
      result.add(map(l.rect));
    }
    return result;
  }

  static double _score(List<Rect> still, List<TrackedFace> locked, bool flip) {
    var sum = 0.0;
    for (final l in locked) {
      final r = flip
          ? Rect.fromLTRB(1 - l.rect.right, l.rect.top, 1 - l.rect.left, l.rect.bottom)
          : l.rect;
      var best = 0.0;
      for (final s in still) {
        final v = FaceTracker.iou(s, r);
        if (v > best) best = v;
      }
      sum += best;
    }
    return sum;
  }
}
