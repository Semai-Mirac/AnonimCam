import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/camera_models.dart';
import '../../domain/face_tracker.dart';
import '../camera_providers.dart';

/// Önizleme uzayında (portrait, FittedBox içinde) yüz efektlerini çizer.
/// Koordinatlar normalize [0..1] gelir; [size] önizleme alanının piksel boyutudur.
class FaceOverlay extends ConsumerWidget {
  const FaceOverlay({
    super.key,
    required this.faces,
    required this.size,
    this.drawEffect = true,
  });

  final ValueListenable<List<TrackedFace>> faces;
  final Size size;

  /// Native video kaydi sirasinda efekt zaten GPU shader ile Texture'a cizildigi
  /// icin false verilir; yalnizca yesil takip cerceveleri + dokunma alani calisir.
  final bool drawEffect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(cameraUiProvider);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _onTap(ref, d.localPosition),
      child: ValueListenableBuilder<List<TrackedFace>>(
        valueListenable: faces,
        builder: (context, list, _) {
          final blurSigma = 4 + 26 * ui.intensity;
          return SizedBox.fromSize(
            size: size,
            child: Stack(
              children: [
                if (drawEffect && ui.effect == AnonymizeEffect.blur)
                  for (final f in list)
                    if (ui.isFaceAnonymized(f.id))
                      Positioned.fromRect(
                        rect: _px(f.rect),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: blurSigma,
                              sigmaY: blurSigma,
                            ),
                            child: const ColoredBox(color: Colors.transparent),
                          ),
                        ),
                      ),
                CustomPaint(
                  size: size,
                  painter: FaceOverlayPainter(
                    faces: list,
                    effect: ui.effect,
                    intensity: ui.intensity,
                    disabledIds: ui.disabledFaceIds,
                    drawEffect: drawEffect,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Rect _px(Rect n) => Rect.fromLTRB(
        n.left * size.width,
        n.top * size.height,
        n.right * size.width,
        n.bottom * size.height,
      );

  void _onTap(WidgetRef ref, Offset local) {
    final p = Offset(local.dx / size.width, local.dy / size.height);
    TrackedFace? hit;
    for (final f in faces.value) {
      if (f.rect.inflate(0.02).contains(p)) {
        if (hit == null ||
            f.rect.width * f.rect.height < hit.rect.width * hit.rect.height) {
          hit = f; // üst üste binenlerde en küçük (öndeki) yüzü seç
        }
      }
    }
    if (hit != null) ref.read(cameraUiProvider.notifier).toggleFace(hit.id);
  }
}

class FaceOverlayPainter extends CustomPainter {
  FaceOverlayPainter({
    required this.faces,
    required this.effect,
    required this.intensity,
    required this.disabledIds,
    this.drawEffect = true,
  });

  final List<TrackedFace> faces;
  final AnonymizeEffect effect;
  final double intensity;
  final Set<int> disabledIds;
  final bool drawEffect;

  @override
  void paint(Canvas canvas, Size size) {
    for (final f in faces) {
      final rect = Rect.fromLTRB(
        f.rect.left * size.width,
        f.rect.top * size.height,
        f.rect.right * size.width,
        f.rect.bottom * size.height,
      );
      final anonymized = !disabledIds.contains(f.id);

      if (drawEffect && anonymized) {
        switch (effect) {
          case AnonymizeEffect.blur:
            break; // BackdropFilter katmanı çizer.
          case AnonymizeEffect.mosaic:
            _mosaic(canvas, rect, f.id);
          case AnonymizeEffect.blackBox:
            canvas.drawRRect(
              RRect.fromRectAndRadius(rect, const Radius.circular(10)),
              Paint()..color = Colors.black.withValues(alpha: 0.9 + 0.1 * intensity),
            );
          case AnonymizeEffect.mask:
            _mask(canvas, rect);
        }
      }
      _brackets(canvas, rect, anonymized ? AppColors.emerald : AppColors.textSecondary);
      _label(canvas, rect, anonymized, f.isStale);
    }
  }

  void _mosaic(Canvas canvas, Rect rect, int id) {
    final cols = (4 + 12 * intensity).round(); // yoğunluk ↑ → daha kaba blok
    final block = rect.width / (18 - cols).clamp(3, 16);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(10)));
    final p = Paint();
    var j = 0;
    for (double y = rect.top; y < rect.bottom; y += block, j++) {
      var i = 0;
      for (double x = rect.left; x < rect.right; x += block, i++) {
        final h = ((i * 73856093) ^ (j * 19349663) ^ (id * 83492791)) & 0xff;
        p.color = Color.lerp(
          const Color(0xFF3A4A45),
          const Color(0xFFB8C7C1),
          h / 255,
        )!;
        canvas.drawRect(Rect.fromLTWH(x, y, block + 0.5, block + 0.5), p);
      }
    }
    canvas.restore();
  }

  void _mask(Canvas canvas, Rect rect) {
    final base = RRect.fromRectAndRadius(rect, const Radius.circular(14));
    canvas.drawRRect(
      base,
      Paint()..color = AppColors.surface.withValues(alpha: 0.95 + 0.05 * intensity),
    );
    final face = Rect.fromCenter(
      center: rect.center,
      width: rect.width * 0.7,
      height: rect.height * 0.8,
    );
    final stroke = Paint()
      ..color = _maskLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, rect.width * 0.015);
    canvas.drawOval(face, stroke);
    final eyeY = face.top + face.height * 0.38;
    for (final dx in [-0.2, 0.2]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(face.center.dx + face.width * dx, eyeY),
            width: face.width * 0.22,
            height: face.height * 0.07,
          ),
          const Radius.circular(8),
        ),
        Paint()..color = _maskLine,
      );
    }
  }

  /// Kayıtlı fotoğraftaki maske ile aynı nötr renk (yeşil takip çerçevesiyle karışmasın).
  static const Color _maskLine = Color(0xFFB8C7C1);

  void _brackets(Canvas canvas, Rect r, Color color) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final l = math.min(r.width, r.height) * 0.2;
    canvas
      ..drawLine(r.topLeft, r.topLeft + Offset(l, 0), p)
      ..drawLine(r.topLeft, r.topLeft + Offset(0, l), p)
      ..drawLine(r.topRight, r.topRight + Offset(-l, 0), p)
      ..drawLine(r.topRight, r.topRight + Offset(0, l), p)
      ..drawLine(r.bottomLeft, r.bottomLeft + Offset(l, 0), p)
      ..drawLine(r.bottomLeft, r.bottomLeft + Offset(0, -l), p)
      ..drawLine(r.bottomRight, r.bottomRight + Offset(-l, 0), p)
      ..drawLine(r.bottomRight, r.bottomRight + Offset(0, -l), p);
  }

  void _label(Canvas canvas, Rect r, bool anonymized, bool stale) {
    final tp = TextPainter(
      text: TextSpan(
        text: anonymized ? 'Gizli' : 'Görünür',
        style: TextStyle(
          color: Colors.black.withValues(alpha: stale ? 0.6 : 1),
          fontSize: math.max(10, r.width * 0.09),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pad = 4.0;
    final bg = Rect.fromLTWH(
      r.left,
      r.bottom + 4,
      tp.width + pad * 2,
      tp.height + 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(bg, const Radius.circular(6)),
      Paint()
        ..color = (anonymized ? AppColors.emerald : AppColors.textSecondary)
            .withValues(alpha: stale ? 0.6 : 0.95),
    );
    tp.paint(canvas, bg.topLeft + Offset(pad, 1));
  }

  @override
  bool shouldRepaint(FaceOverlayPainter old) => true;
}
