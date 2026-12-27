import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/glass_widgets.dart';
import '../../../settings/presentation/settings_providers.dart';
import '../camera_providers.dart';
import 'camera_extras.dart';

class CameraTopBar extends ConsumerWidget {
  const CameraTopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cam = ref.watch(cameraUiProvider);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(cameraUiProvider.notifier);

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      borderRadius: 24,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Flaş',
            onPressed: notifier.toggleFlash,
            icon: Icon(
              cam.flashOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              color: cam.flashOn ? Colors.amber : AppColors.textPrimary,
            ),
          ),
          IconButton(
            tooltip: 'Kamerayı çevir',
            onPressed: notifier.toggleCamera,
            icon: const Icon(Icons.flip_camera_ios_rounded,
                color: AppColors.textPrimary),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    settings.quality.label,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 8),
                  EmeraldPillBadge(
                    label: 'EXIF Temizleme',
                    icon: Icons.verified_user_rounded,
                    color: settings.autoExifRemoval
                        ? AppColors.emerald
                        : AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Ayarlar',
            onPressed: () => pushPausingCamera(context, ref, AppRoutes.settings),
            icon: const Icon(Icons.settings_rounded,
                color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }
}
