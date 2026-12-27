import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/storage_guard.dart';
import '../../settings/presentation/settings_providers.dart';
import '../../vault/presentation/vault_providers.dart';
import '../data/photo_capture_service.dart';
import 'camera_pipeline.dart';
import 'camera_providers.dart';

/// Deklanşör: depolama alanını kontrol eder, durumu kilitler, fotoğrafı çeker,
/// efektleri piksellere işler, EXIF'i temizler ve AES-256-GCM ile şifreleyerek
/// Gizli Galeri'ye kaydeder. Şifresiz geçici dosyalar güvenli şekilde silinir.
Future<void> capturePhoto(WidgetRef ref) async {
  final ui = ref.read(cameraUiProvider);
  if (ui.isProcessingPhoto) return;

  final notifier = ref.read(cameraUiProvider.notifier);
  final pipeline = ref.read(cameraPipelineProvider.notifier);
  final vaultRepo = ref.read(vaultRepositoryProvider);
  final stripExif = ref.read(settingsProvider).autoExifRemoval;

  final staging = await vaultRepo.stagingDir();
  final enoughSpace = await SystemIoBridge.hasEnoughSpace(
    staging.path,
    SystemIoBridge.minPhotoFreeBytes,
  );
  if (!enoughSpace) {
    notifier.showMessage('Yetersiz depolama alanı • Kayıt yapılamadı');
    return;
  }

  // Çekim anındaki durumu kilitle.
  final locked = List.of(pipeline.faces.value);
  final disabled = {...ui.disabledFaceIds};
  final effect = ui.effect;
  final intensity = ui.intensity;
  final front = ui.isFrontCamera;

  notifier.setProcessing(true);
  try {
    final shot = await pipeline.takePicture();
    if (shot == null) {
      notifier.showMessage('Kamera hazır değil');
      return;
    }

    final result = await PhotoCaptureService.process(
      shot: shot,
      outDir: staging,
      locked: locked,
      disabledIds: disabled,
      effect: effect,
      intensity: intensity,
      isFrontCamera: front,
    );

    // İkili EXIF temizleme + AES-256-GCM şifreleme + düz geçici dosyanın imhası.
    await vaultRepo.ingestPhoto(
      plainJpegPath: result.path,
      stripMetadata: stripExif,
    );
    await ref.read(vaultProvider.notifier).refresh();

    notifier.showMessage(
      result.regionCount == 0
          ? 'Yüz bulunamadı • AES-256 kasaya kaydedildi'
          : '${result.regionCount} yüz gizlendi • AES-256 kasaya kaydedildi',
    );
  } catch (e, st) {
    debugPrint('Fotoğraf çekimi başarısız: $e\n$st');
    notifier.showMessage('Fotoğraf kaydedilemedi');
  } finally {
    notifier.setProcessing(false);
  }
}
