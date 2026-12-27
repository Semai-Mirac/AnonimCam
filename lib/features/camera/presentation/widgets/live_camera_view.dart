import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../camera_pipeline.dart';
import '../video_recording_controller.dart';
import 'face_overlay.dart';

class LiveCameraView extends ConsumerWidget {
  const LiveCameraView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rec = ref.watch(videoRecordingProvider);
    if (rec.isRecording && rec.textureId != null) {
      final size = Size(
        math.min(rec.width, rec.height).toDouble(),
        math.max(rec.width, rec.height).toDouble(),
      );
      final recController = ref.read(videoRecordingProvider.notifier);
      return SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Texture(textureId: rec.textureId!),
                FaceOverlay(
                  faces: recController.overlayFaces,
                  size: size,
                  drawEffect: false,
                ),
              ],
            ),
          ),
        ),
      );
    }

    final pipeline = ref.watch(cameraPipelineProvider);
    final notifier = ref.read(cameraPipelineProvider.notifier);

    switch (pipeline.status) {
      case PipelineStatus.ready:
        final c = pipeline.controller;
        if (c != null && c.value.isInitialized) {
          return _Preview(controller: c, notifier: notifier);
        }
        return const _Loading();
      case PipelineStatus.initializing:
      case PipelineStatus.paused:
        return const _Loading();
      case PipelineStatus.permissionDenied:
        return _Message(
          icon: Icons.no_photography_rounded,
          title: 'Kamera izni gerekli',
          body: 'AnonimCam yüzleri gerçek zamanlı anonimleştirmek için kameraya '
              'erişmelidir. Görüntüler yalnızca cihazınızda işlenir.\n\n'
              'Lütfen cihaz Ayarlar > Uygulamalar > AnonimCam bölümünden '
              'kamera iznini verin.',
          onRetry: notifier.start,
        );
      case PipelineStatus.error:
        return _Message(
          icon: Icons.error_outline_rounded,
          title: 'Kamera başlatılamadı',
          body: pipeline.message ?? 'Bilinmeyen hata',
          onRetry: notifier.start,
        );
    }
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.controller, required this.notifier});

  final CameraController controller;
  final CameraPipelineNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final ps = controller.value.previewSize!;
    // Portrait'e kilitli: önizleme boyutu (yatay) → dik.
    final size = Size(math.min(ps.width, ps.height), math.max(ps.width, ps.height));
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(controller),
              FaceOverlay(faces: notifier.faces, size: size),
            ],
          ),
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppColors.background,
      child: Center(
        child: CircularProgressIndicator(color: AppColors.emerald),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.body,
    required this.onRetry,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.background,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: AppColors.textSecondary),
              const SizedBox(height: 16),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(body,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 20),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: AppColors.emerald),
                onPressed: onRetry,
                child: const Text('Tekrar Dene'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
