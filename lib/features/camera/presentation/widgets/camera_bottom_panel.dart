import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/glass_widgets.dart';
import '../../../settings/presentation/settings_providers.dart';
import '../../../vault/domain/vault_models.dart';
import '../../../vault/presentation/vault_lock_controller.dart';
import '../../../vault/presentation/vault_providers.dart';
import '../../domain/camera_models.dart';
import '../camera_providers.dart';
import '../photo_capture_controller.dart';
import '../video_recording_controller.dart';
import 'camera_extras.dart';

class CameraBottomPanel extends ConsumerWidget {
  const CameraBottomPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effect = ref.watch(cameraUiProvider.select((s) => s.effect));
    final intensity = ref.watch(cameraUiProvider.select((s) => s.intensity));
    final notifier = ref.read(cameraUiProvider.notifier);

    return GlassContainer(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      borderRadius: 28,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _ModeSwitch(),
          const SizedBox(height: 8),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: AnonymizeEffect.values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final e = AnonymizeEffect.values[i];
                final selected = e == effect;
                return GestureDetector(
                  onTap: () => notifier.setEffect(e),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.emerald.withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: selected
                            ? AppColors.emerald
                            : AppColors.glassBorder,
                      ),
                    ),
                    child: Text(
                      e.label,
                      style: TextStyle(
                        color: selected
                            ? AppColors.emerald
                            : AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Yoğunluk: %${(intensity * 100).round()}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: AppColors.emerald,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: AppColors.emerald,
                    overlayColor: AppColors.emerald.withValues(alpha: 0.15),
                    trackHeight: 3,
                  ),
                  child: Slider(
                    value: intensity,
                    divisions: 100,
                    onChanged: notifier.setIntensity,
                  ),
                ),
              ),
            ],
          ),
          const Row(
            children: [
              Expanded(child: Align(alignment: Alignment.centerLeft, child: _VaultButton())),
              _MainButton(),
              Expanded(child: Align(alignment: Alignment.centerRight, child: _AudioToggle())),
            ],
          ),
        ],
      ),
    );
  }
}

class _VaultButton extends ConsumerWidget {
  const _VaultButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unlocked = ref.watch(vaultLockProvider.select((s) => s.isUnlocked));
    final count = ref.watch(vaultProvider.select((s) => s.items.length));
    final latestItem = ref.watch(vaultProvider.select(
      (s) => s.items.isEmpty ? null : s.items.first,
    ));

    return GestureDetector(
      onTap: () => pushPausingCamera(context, ref, AppRoutes.vault),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1F3A33), AppColors.surface],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: AppColors.emerald.withValues(alpha: 0.6)),
            ),
            child: (!unlocked || latestItem == null || latestItem.isVideo)
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.lock_rounded,
                          color: AppColors.emerald, size: 24),
                      if (count > 0)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.emerald,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '$count',
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                    ],
                  )
                : _UnlockedPreviewThumb(item: latestItem),
          ),
          const SizedBox(height: 4),
          const Text('Gizli Galeri',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 10)),
        ],
      ),
    );
  }
}

class _UnlockedPreviewThumb extends ConsumerWidget {
  const _UnlockedPreviewThumb({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(vaultRepositoryProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: repo.loadThumbnailBytes(item),
            builder: (context, snap) {
              final b = snap.data;
              if (b == null) return const SizedBox();
              return Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true);
            },
          ),
          const Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: EdgeInsets.all(3),
              child: Icon(Icons.lock_open_rounded,
                  color: AppColors.emerald, size: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeSwitch extends ConsumerWidget {
  const _ModeSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(cameraUiProvider.select((s) => s.mode));
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final m in CaptureMode.values)
          GestureDetector(
            onTap: () => ref.read(cameraUiProvider.notifier).setMode(m),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: m == mode
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                m.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: m == mode ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MainButton extends ConsumerWidget {
  const _MainButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(cameraUiProvider.select((s) => s.mode));
    return mode == CaptureMode.photo
        ? const _ShutterButton()
        : const _RecordButton();
  }
}

class _ShutterButton extends ConsumerWidget {
  const _ShutterButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy =
        ref.watch(cameraUiProvider.select((s) => s.isProcessingPhoto));
    return GestureDetector(
      onTap: busy ? null : () => capturePhoto(ref),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 76,
        height: 76,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: busy ? AppColors.textSecondary : Colors.white,
            width: 4,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: busy ? Colors.white24 : Colors.white,
          ),
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: AppColors.emerald,
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

class _RecordButton extends ConsumerWidget {
  const _RecordButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rec = ref.watch(cameraUiProvider.select((s) => s.isRecording));
    final busy = ref.watch(videoRecordingProvider.select((s) => s.isBusy));
    return GestureDetector(
      onTap: busy
          ? null
          : () => ref.read(videoRecordingProvider.notifier).toggleRecording(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        width: 76,
        height: 76,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: rec ? AppColors.recordRed : Colors.white,
            width: 4,
          ),
          boxShadow: rec
              ? [
                  BoxShadow(
                    color: AppColors.recordRed.withValues(alpha: 0.5),
                    blurRadius: 18,
                    spreadRadius: 2,
                  ),
                ]
              : const [],
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          margin: EdgeInsets.all(rec ? 14 : 0),
          decoration: BoxDecoration(
            color: rec ? AppColors.recordRed : Colors.white,
            borderRadius: BorderRadius.circular(rec ? 8 : 40),
          ),
        ),
      ),
    );
  }
}

class _AudioToggle extends ConsumerWidget {
  const _AudioToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(settingsProvider.select((s) => s.audioAnonymization));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.scale(
          scale: 0.85,
          child: Switch(
            value: on,
            onChanged:
                ref.read(settingsProvider.notifier).setAudioAnonymization,
            activeThumbColor: Colors.white,
            activeTrackColor: AppColors.emerald,
            inactiveThumbColor: AppColors.textSecondary,
            inactiveTrackColor: AppColors.surface,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic_rounded,
                size: 11, color: on ? AppColors.emerald : AppColors.textSecondary),
            const SizedBox(width: 2),
            const Flexible(
              child: Text('Ses Anon.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 10)),
            ),
          ],
        ),
      ],
    );
  }
}
