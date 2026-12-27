import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/presentation/settings_providers.dart';
import '../camera_pipeline.dart';

/// Başka bir ekran açılırken kamera akışını/AI'yı durdurur, dönünce sürdürür
/// (gereksiz ısınmayı önler).
Future<void> pushPausingCamera(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final pipeline = ref.read(cameraPipelineProvider.notifier);
  await pipeline.pauseDetection();
  if (!context.mounted) {
    await pipeline.resumeDetection();
    return;
  }
  await context.push(path);
  await pipeline.resumeDetection();
}

/// İsteğe bağlı FPS / tespit gecikmesi göstergesi.
class DetectionHud extends ConsumerWidget {
  const DetectionHud({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(settingsProvider.select((s) => s.debugHud));
    if (!enabled) return const SizedBox.shrink();
    final stats = ref.read(cameraPipelineProvider.notifier).stats;
    return ValueListenableBuilder<DetectionStats>(
      valueListenable: stats,
      builder: (context, s, _) {
        return Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            'AI ${s.fps} fps • ${s.latencyMs.toStringAsFixed(0)} ms • '
            'Yüz ${s.faceCount}\n${s.frameInfo}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.emerald,
              fontSize: 11,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        );
      },
    );
  }
}
