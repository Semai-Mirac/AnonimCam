import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/storage_guard.dart';
import '../../../core/security/vault_crypto_service.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_providers.dart';
import '../../vault/presentation/vault_providers.dart';
import '../data/native_video_recorder.dart';
import '../domain/face_tracker.dart';
import 'camera_pipeline.dart';
import 'camera_providers.dart';

class VideoRecordingState {
  const VideoRecordingState({
    this.isRecording = false,
    this.isBusy = false,
    this.textureId,
    this.width = 1080,
    this.height = 1920,
    this.fps = 30,
  });

  final bool isRecording;
  final bool isBusy;

  /// Aktif native kayıt sırasında Flutter `Texture` ile gösterilecek GPU yüzeyi.
  final int? textureId;
  final int width;
  final int height;
  final int fps;

  VideoRecordingState copyWith({
    bool? isRecording,
    bool? isBusy,
    int? textureId,
    bool clearTexture = false,
    int? width,
    int? height,
    int? fps,
  }) {
    return VideoRecordingState(
      isRecording: isRecording ?? this.isRecording,
      isBusy: isBusy ?? this.isBusy,
      textureId: clearTexture ? null : (textureId ?? this.textureId),
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
    );
  }
}

/// Android ve iOS native video kayıt denetleyicisi.
/// - Düşük depolama alanını kayıt başında ve kayıt sırasında (watchdog) denetler.
/// - Kayıt bittiğinde MP4 metadata kutularını temizler, akış tabanlı AES-256-GCM
///   ile şifreli kasaya taşır ve geçici düz MP4'ü güvenli şekilde siler.
/// - Gelen arama / arka plana geçiş durumunda (`handleAppBackgrounded`) yarım
///   kaydı güvenle sonlandırır veya bozuk dosyayı temizler.
class VideoRecordingController extends Notifier<VideoRecordingState> {
  final NativeVideoRecorder _recorder = NativeVideoRecorder();
  StreamSubscription<List<TrackedFace>>? _facesSub;
  Timer? _storageWatchdog;
  String? _activeStagingPath;

  /// Kayıt sırasında UI-only yeşil takip çerçeveleri (MP4'e ASLA basılmaz).
  final ValueNotifier<List<TrackedFace>> overlayFaces =
      ValueNotifier<List<TrackedFace>>(const []);

  @override
  VideoRecordingState build() {
    ref.listen(cameraUiProvider.select((s) => s.effect), (_, e) {
      if (state.isRecording) _recorder.setEffect(e.index);
    });
    ref.listen(cameraUiProvider.select((s) => s.intensity), (_, v) {
      if (state.isRecording) _recorder.setIntensity(v);
    });
    ref.listen(cameraUiProvider.select((s) => s.disabledFaceIds), (_, ids) {
      if (state.isRecording) _recorder.setDisabledFaces(ids.toList());
    });
    ref.listen(settingsProvider.select((s) => s.audioAnonymization), (_, on) {
      if (state.isRecording) _recorder.setAudioAnonymization(on);
    });

    ref.onDispose(() {
      _storageWatchdog?.cancel();
      _facesSub?.cancel();
      overlayFaces.dispose();
    });
    return const VideoRecordingState();
  }

  Future<void> toggleRecording() async {
    if (state.isBusy) return;
    if (state.isRecording) {
      await stop();
    } else {
      await start();
    }
  }

  Future<void> start() async {
    final uiNotifier = ref.read(cameraUiProvider.notifier);
    if (!_recorder.isSupported) {
      uiNotifier.showMessage('Video kaydı bu platformda desteklenmiyor');
      return;
    }

    final vaultRepo = ref.read(vaultRepositoryProvider);
    final staging = await vaultRepo.stagingDir();
    final enoughSpace = await SystemIoBridge.hasEnoughSpace(
      staging.path,
      SystemIoBridge.minVideoStartFreeBytes,
    );
    if (!enoughSpace) {
      uiNotifier.showMessage('Yetersiz depolama alanı • Video başlatılamadı');
      return;
    }

    final ui = ref.read(cameraUiProvider);
    final settings = ref.read(settingsProvider);
    final (w, h, fps) = switch (settings.quality) {
      RecordingQuality.hd30 => (720, 1280, 30),
      RecordingQuality.fhd30 => (1080, 1920, 30),
      RecordingQuality.fhd60 => (1080, 1920, 60),
    };

    state = state.copyWith(isBusy: true);
    final pipeline = ref.read(cameraPipelineProvider.notifier);
    final outPath =
        '${staging.path}/RAW_VID_${DateTime.now().millisecondsSinceEpoch}.mp4';
    _activeStagingPath = outPath;

    try {
      await pipeline.suspend();

      final info = await _recorder.startRecording(
        outputPath: outPath,
        width: w,
        height: h,
        fps: fps,
        isFrontCamera: ui.isFrontCamera,
        effect: ui.effect.index,
        intensity: ui.intensity,
        disabledIds: ui.disabledFaceIds.toList(),
        highAccuracy: settings.detectionMode == DetectionMode.accuracy,
        enableAudio: true,
        audioAnonymization: settings.audioAnonymization,
      );

      _facesSub?.cancel();
      _facesSub = _recorder.faceEvents.listen((faces) {
        overlayFaces.value = faces;
      });

      _startStorageWatchdog(staging.path);

      state = state.copyWith(
        isRecording: true,
        isBusy: false,
        textureId: info.textureId >= 0 ? info.textureId : null,
        width: info.width,
        height: info.height,
        fps: info.fps,
      );
      uiNotifier.setRecording(true);
      final audioNote = !info.audioEnabled
          ? ' • Sessiz (Mikrofon izni kapalı)'
          : (settings.audioAnonymization ? ' • Ses Anon.' : '');
      uiNotifier.showMessage(
        'Kayıt başladı (${info.width}×${info.height} • ${info.fps}fps$audioNote)',
      );
    } catch (e, st) {
      debugPrint('Video kaydı başlatılamadı: $e\n$st');
      await _wipeStagingLeftovers(outPath);
      _activeStagingPath = null;
      state =
          state.copyWith(isRecording: false, isBusy: false, clearTexture: true);
      uiNotifier.setRecording(false);
      uiNotifier.showMessage('Video kaydı başlatılamadı');
      await pipeline.start();
    }
  }

  void _startStorageWatchdog(String stagingPath) {
    _storageWatchdog?.cancel();
    _storageWatchdog = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!state.isRecording || state.isBusy) return;
      final ok = await SystemIoBridge.hasEnoughSpace(
        stagingPath,
        SystemIoBridge.minVideoContinueFreeBytes,
      );
      if (!ok && state.isRecording && !state.isBusy) {
        await stop(lowStorageAutoStop: true);
      }
    });
  }

  /// Gelen arama veya uygulamanın arka plana alınması durumunda çağrılır.
  Future<void> handleAppBackgrounded() async {
    if (!state.isRecording && !state.isBusy) return;
    await stop(resumeCameraAfter: false, interrupted: true);
  }

  Future<void> stop({
    bool resumeCameraAfter = true,
    bool lowStorageAutoStop = false,
    bool interrupted = false,
  }) async {
    if (!state.isRecording) return;
    _storageWatchdog?.cancel();
    _storageWatchdog = null;

    final uiNotifier = ref.read(cameraUiProvider.notifier);
    final pipeline = ref.read(cameraPipelineProvider.notifier);
    final vaultRepo = ref.read(vaultRepositoryProvider);
    final stripMeta = ref.read(settingsProvider).autoExifRemoval;
    final stagingPath = _activeStagingPath;
    _activeStagingPath = null;

    state = state.copyWith(isBusy: true);
    try {
      await _facesSub?.cancel();
      _facesSub = null;
      overlayFaces.value = const [];

      final result = await _recorder.stopRecording();
      final outFile = File(result.path);
      if (outFile.existsSync() && outFile.lengthSync() > 0) {
        await vaultRepo.ingestVideo(
          plainMp4Path: result.path,
          durationMs: result.durationMs,
          stripMetadata: stripMeta,
        );
        await ref.read(vaultProvider.notifier).refresh();

        final sec = (result.durationMs / 1000).toStringAsFixed(1);
        if (lowStorageAutoStop) {
          uiNotifier.showMessage(
            'Depolama azaldı • Video güvenle şifrelendi ($sec sn)',
          );
        } else if (interrupted) {
          uiNotifier.showMessage('Kesinti algılandı • Video kasaya korundu');
        } else {
          uiNotifier.showMessage(
            'Video şifrelendi ($sec sn) • Gizli Galeri',
          );
        }
      } else if (stagingPath != null) {
        await _wipeStagingLeftovers(stagingPath);
      }
    } catch (e, st) {
      debugPrint('Video kaydı durdurulamadı: $e\n$st');
      if (stagingPath != null) {
        await _wipeStagingLeftovers(stagingPath);
      }
      if (!interrupted) {
        uiNotifier.showMessage('Kayıt çok kısa veya tamamlanamadı');
      }
    } finally {
      state =
          state.copyWith(isRecording: false, isBusy: false, clearTexture: true);
      uiNotifier.setRecording(false);
      if (resumeCameraAfter) {
        await pipeline.start();
      }
    }
  }

  Future<void> _wipeStagingLeftovers(String basePath) async {
    for (final candidate in [basePath, '$basePath.part', '$basePath.part.mp4']) {
      await VaultCryptoService.secureDelete(candidate);
    }
  }
}

final videoRecordingProvider =
    NotifierProvider<VideoRecordingController, VideoRecordingState>(
  VideoRecordingController.new,
);
