import 'dart:ui';

/// Tespit sonucu (normalize, genişletilmemiş).
class RawFace {
  const RawFace(this.rect, this.trackingId);
  final Rect rect;
  final int? trackingId;
}

/// Takip edilen, genişletilmiş ve yumuşatılmış yüz.
class TrackedFace {
  const TrackedFace({
    required this.id,
    required this.rect,
    required this.isStale,
  });

  final int id;

  /// Normalize [0..1], kimlik sızmasına karşı genişletilmiş + yumuşatılmış.
  final Rect rect;

  /// Bu karede tespit edilmedi, kısa süreli tampondan gösteriliyor.
  final bool isStale;
}

// ESKİ KOD:
// class _Track {
//   _Track(this.rect, this.lastSeenMs);
//   Rect rect;
//   int lastSeenMs;
//   bool seenThisFrame = true;
// }
//
// DEĞİŞİKLİK NEDENİ:
// Kamera akış hızı ile ML Kit çıkarım gecikmesi arasındaki milisaniye farkından
// doğan "efektin yüzün gerisinde kalması" sorununu çözmek için her Tracking ID'ye
// hız vektörü (`velocity`) ve son güncellenme zamanı eklendi.
class _Track {
  _Track(this.rect, this.lastSeenMs)
      : rawCenter = rect.center,
        lastUpdateMs = lastSeenMs;
  Rect rect;
  Offset rawCenter;
  Offset velocity = Offset.zero; // normalize birim / ms
  int lastSeenMs;
  int lastUpdateMs;
  bool seenThisFrame = true;
}

/// Tracking ID bazlı EMA konum yumuşatma + hız vektörü ileri tahminleme + kayıp yüz tamponu.
class FaceTracker {
  FaceTracker({
    this.expandFactor = 0.13,
    this.graceMs = 200,
    this.minAlpha = 0.45,
    this.maxAlpha = 0.9,
    this.reassignIou = 0.35,
    this.predictionLeadMs = 0.0,
  });

  /// Her yönden genişletme oranı (kutu genişliği/yüksekliğinin %13'ü).
  final double expandFactor;

  /// Yüz kaybolunca kutuyu tutma süresi (ms).
  final int graceMs;
  final double minAlpha;
  final double maxAlpha;

  /// ML Kit yeni ID verirse, kayıp bir izle bu IoU üstündeyse kimliği devral.
  final double reassignIou;

  /// ML Kit çıkarım gecikmesini telafi etmek için ileri tahminleme süresi (ms).
  final double predictionLeadMs;

  final Map<int, _Track> _tracks = {};

  /// ML Kit trackingId → kararlı iç kimlik.
  final Map<int, int> _alias = {};
  int _nextSyntheticId = -1;

  void reset() {
    _tracks.clear();
    _alias.clear();
    _nextSyntheticId = -1;
  }

  List<TrackedFace> update(List<RawFace> detections, int nowMs) {
    for (final t in _tracks.values) {
      t.seenThisFrame = false;
    }

    // 1. geçiş: ML Kit ID'si zaten bilinen yüzler.
    final pending = <RawFace>[];
    for (final d in detections) {
      final tid = d.trackingId;
      final stable = tid == null ? null : _alias[tid];
      if (stable != null && _tracks.containsKey(stable)) {
        _apply(stable, _expand(d.rect), nowMs);
      } else {
        pending.add(d);
      }
    }

    // 2. geçiş: yeni / ID'siz yüzler → kayıp izlerle eşleştir, yoksa yeni iz.
    for (final d in pending) {
      final expanded = _expand(d.rect);
      final match = _bestLostMatch(expanded);
      final int stable;
      if (match != null) {
        stable = match;
      } else {
        stable = d.trackingId ?? _nextSyntheticId--;
      }
      if (d.trackingId != null) _alias[d.trackingId!] = stable;
      _apply(stable, expanded, nowMs);
    }

    _tracks.removeWhere((id, t) => nowMs - t.lastSeenMs > graceMs);
    _alias.removeWhere((_, stable) => !_tracks.containsKey(stable));

    // Ara / kayıp karelerde hız vektörü ile doğrusal ileri tahminleme (linear extrapolation).
    for (final t in _tracks.values) {
      if (!t.seenThisFrame) {
        final dt = (nowMs - t.lastUpdateMs).clamp(0, graceMs);
        if (dt > 0 && t.velocity != Offset.zero) {
          t.rect = _shiftClamped(t.rect, t.velocity * dt.toDouble());
          t.velocity = t.velocity * 0.85;
        }
        t.lastUpdateMs = nowMs;
      }
    }

    return [
      for (final e in _tracks.entries)
        TrackedFace(
          id: e.key,
          rect: e.value.rect,
          isStale: !e.value.seenThisFrame,
        ),
    ];
  }

  // ESKİ KOD:
  // void _apply(int id, Rect expanded, int nowMs) {
  //   final t = _tracks[id];
  //   if (t == null) {
  //     _tracks[id] = _Track(expanded, nowMs);
  //     return;
  //   }
  //   final shift = (expanded.center - t.rect.center).distance;
  //   final alpha = (minAlpha + shift * 4).clamp(minAlpha, maxAlpha);
  //   t.rect = Rect.lerp(t.rect, expanded, alpha)!;
  //   t.lastSeenMs = nowMs;
  //   t.seenThisFrame = true;
  // }
  //
  // DEĞİŞİKLİK NEDENİ:
  // Hızlı kafa veya kamera hareketlerinde yüzün hız vektörü (`velocity`) hesaplanarak
  // `predictionLeadMs` kadar ileri tahminleme (linear extrapolation) uygulanır; böylece
  // maske hareket eden yüzün gerisinde kalmaz.
  void _apply(int id, Rect expanded, int nowMs) {
    final t = _tracks[id];
    if (t == null) {
      _tracks[id] = _Track(expanded, nowMs);
      return;
    }
    final dt = nowMs - t.lastSeenMs;
    if (dt > 0 && dt <= 500) {
      const maxV = 0.004;
      final instVx =
          ((expanded.center.dx - t.rawCenter.dx) / dt).clamp(-maxV, maxV);
      final instVy =
          ((expanded.center.dy - t.rawCenter.dy) / dt).clamp(-maxV, maxV);
      final inst = Offset(instVx, instVy);
      t.velocity = t.velocity == Offset.zero
          ? inst
          : Offset.lerp(t.velocity, inst, 0.6)!;
    } else if (dt > 500) {
      t.velocity = Offset.zero;
    }

    final projected = predictionLeadMs > 0 && t.velocity != Offset.zero
        ? _shiftClamped(expanded, t.velocity * predictionLeadMs)
        : expanded;

    final shift = (projected.center - t.rect.center).distance;
    final alpha = (minAlpha + shift * 4).clamp(minAlpha, maxAlpha);
    t.rect = Rect.lerp(t.rect, projected, alpha)!;
    t.rawCenter = expanded.center;
    t.lastSeenMs = nowMs;
    t.lastUpdateMs = nowMs;
    t.seenThisFrame = true;
  }

  static Rect _shiftClamped(Rect r, Offset delta) {
    final w = r.width;
    final h = r.height;
    final left = (r.left + delta.dx).clamp(0.0, (1.0 - w).clamp(0.0, 1.0));
    final top = (r.top + delta.dy).clamp(0.0, (1.0 - h).clamp(0.0, 1.0));
    return Rect.fromLTWH(left, top, w, h);
  }

  int? _bestLostMatch(Rect r) {
    int? best;
    var bestIou = reassignIou;
    for (final e in _tracks.entries) {
      if (e.value.seenThisFrame) continue;
      final v = iou(e.value.rect, r);
      if (v > bestIou) {
        bestIou = v;
        best = e.key;
      }
    }
    return best;
  }

  Rect _expand(Rect r) => expand(r, expandFactor);

  /// Dikdörtgeni her yönden [factor] oranında genişletir ve [0..1]'e kırpar.
  static Rect expand(Rect r, double factor) {
    final dx = r.width * factor;
    final dy = r.height * factor;
    return Rect.fromLTRB(
      (r.left - dx).clamp(0.0, 1.0),
      (r.top - dy).clamp(0.0, 1.0),
      (r.right + dx).clamp(0.0, 1.0),
      (r.bottom + dy).clamp(0.0, 1.0),
    );
  }

  static double iou(Rect a, Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final inter = i.width * i.height;
    final union = a.width * a.height + b.width * b.height - inter;
    return union <= 0 ? 0 : inter / union;
  }
}
