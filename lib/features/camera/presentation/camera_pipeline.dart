import 'dart:async';
import 'dart:io' show Platform;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_providers.dart';
import '../data/input_image_factory.dart';
import '../domain/face_tracker.dart';
import 'camera_providers.dart';

enum PipelineStatus { initializing, ready, paused, permissionDenied, error }

class PipelineState {
  const PipelineState(this.status, {this.controller, this.message});
  final PipelineStatus status;
  final CameraController? controller;
  final String? message;
}

class DetectionStats {
  const DetectionStats({
    this.fps = 0,
    this.latencyMs = 0,
    this.faceCount = 0,
    this.frameInfo = '-',
  });
  final int fps;
  final double latencyMs;
  final int faceCount;
  final String frameInfo;
}

extension on RecordingQuality {
  // ESKİ KOD:
  // ResolutionPreset get preset => switch (this) {
  //       RecordingQuality.hd30 => ResolutionPreset.high, // 720p
  //       RecordingQuality.fhd30 => ResolutionPreset.veryHigh, // 1080p
  //       RecordingQuality.fhd60 => ResolutionPreset.veryHigh,
  //     };
  //
  // DEĞİŞİKLİK NEDENİ:
  // Canlı vizörde `ResolutionPreset.veryHigh` (1080p) kullanıldığında Android CameraX
  // saniyede 30 kez ~3.1 MB YUV verisini Native katmandan Dart ana iş parçacığına
  // kopyalayarak (~93 MB/sn) vizörün video hızına yetişememesine yol açıyordu.
  // Video kaydı zaten kendi native CameraX/AVFoundation hattında seçili tam kalitede
  // (1080p 30/60fps) açıldığı için canlı vizör akışı 720p (`ResolutionPreset.high`)
  // seviyesine sabitlenerek kare kopyalama yükü 2.25 kat düşürüldü.
  ResolutionPreset get preset => ResolutionPreset.high;
  int get fps => this == RecordingQuality.fhd60 ? 60 : 30;
}

/// Kamera akışı + ML Kit yüz tespiti + takip hattı.
class CameraPipelineNotifier extends Notifier<PipelineState> {
  CameraController? _controller;
  CameraDescription? _description;
  FaceDetector? _detector;
  // ESKİ KOD:
  // final FaceTracker _tracker = FaceTracker(expandFactor: 0.14, graceMs: 240);
  //
  // DEĞİŞİKLİK NEDENİ:
  // ML Kit tespit gecikmesini (~25-30 ms) telafi edip hızlı hareketlerde efektin yüzün
  // gerisinde kalmasını önlemek için `predictionLeadMs: 28` hız vektörü tahminlemesi aktif edildi.
  final FaceTracker _tracker = FaceTracker(
    expandFactor: 0.14,
    graceMs: 240,
    predictionLeadMs: 28,
  );

  /// Painter/HUD yüksek frekansla güncellendiği için Riverpod dışında tutulur.
  final ValueNotifier<List<TrackedFace>> faces =
      ValueNotifier<List<TrackedFace>>(const []);
  final ValueNotifier<DetectionStats> stats =
      ValueNotifier<DetectionStats>(const DetectionStats());

  final Stopwatch _clock = Stopwatch()..start();
  bool _isDetecting = false;
  bool _streaming = false;
  bool _disposed = false;
  int _generation = 0;
  int _lastStartMs = -1000;
  double _latencyEma = 0;
  int _frames = 0;
  int _fps = 0;
  int _fpsWindowStart = 0;

  DetectionMode get _mode => ref.read(settingsProvider).detectionMode;

  /// Hız Odaklı ≈ 15 kare/sn, Yüksek Doğruluk ≈ 10 kare/sn.
  int get _minIntervalMs => _mode == DetectionMode.speed ? 66 : 100;

  @override
  PipelineState build() {
    ref.onDispose(_onDispose);

    ref.listen(settingsProvider.select((s) => s.detectionMode), (_, __) {
      _createDetector();
    });
    ref.listen(settingsProvider.select((s) => s.quality), (prev, next) {
      if (prev != next) start();
    });
    ref.listen(cameraUiProvider.select((s) => s.isFrontCamera), (prev, next) {
      if (prev != next) start();
    });
    ref.listen(cameraUiProvider.select((s) => s.flashOn), (_, on) {
      _applyFlash(on);
    });

    _createDetector();
    Future.microtask(start);
    return const PipelineState(PipelineStatus.initializing);
  }

  void _setState(PipelineState s) {
    if (!_disposed) state = s;
  }

  void _createDetector() {
    final old = _detector;
    _detector = FaceDetector(
      options: FaceDetectorOptions(
        performanceMode: _mode == DetectionMode.speed
            ? FaceDetectorMode.fast
            : FaceDetectorMode.accurate,
        enableTracking: true,
        enableLandmarks: false,
        enableContours: false,
        enableClassification: false,
        minFaceSize: 0.075,
      ),
    );
    if (old != null) {
      Future.delayed(const Duration(milliseconds: 400), old.close);
    }
  }

  Future<void> start() async {
    if (_disposed) return;
    final gen = ++_generation;
    _setState(const PipelineState(PipelineStatus.initializing));
    await WidgetsBinding.instance.endOfFrame;
    await _teardown();
    if (gen != _generation || _disposed) return;

    try {
      final cameras = await availableCameras();
      final wantFront = ref.read(cameraUiProvider).isFrontCamera;
      final lens =
          wantFront ? CameraLensDirection.front : CameraLensDirection.back;
      final desc = cameras.firstWhere(
        (c) => c.lensDirection == lens,
        orElse: () => cameras.first,
      );
      final quality = ref.read(settingsProvider).quality;

      final controller = CameraController(
        desc,
        quality.preset,
        enableAudio: false,
        fps: quality.fps,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      if (gen != _generation || _disposed) {
        await controller.dispose();
        return;
      }
      try {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}

      _controller = controller;
      _description = desc;
      _setState(PipelineState(PipelineStatus.ready, controller: controller));
      await _applyFlash(ref.read(cameraUiProvider).flashOn);
      await _startStream();
    } on CameraException catch (e) {
      if (gen != _generation) return;
      if (e.code.startsWith('CameraAccess')) {
        _setState(PipelineState(PipelineStatus.permissionDenied,
            message: e.description));
      } else {
        _setState(PipelineState(PipelineStatus.error,
            message: '${e.code}: ${e.description ?? ''}'));
      }
    } catch (e) {
      if (gen != _generation) return;
      _setState(PipelineState(PipelineStatus.error, message: '$e'));
    }
  }

  /// Fotoğraf çeker (kare akışı açıkken de çalışır). Hazır değilse null.
  Future<XFile?> takePicture() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) {
      return null;
    }
    return c.takePicture();
  }

  /// Uygulama arka plana alınınca kamerayı tamamen bırakır.
  Future<void> suspend() async {
    _generation++;
    await _teardown();
    _setState(const PipelineState(PipelineStatus.paused));
  }

  /// Başka bir ekran açılırken yalnızca kare akışını (ve AI'yı) durdurur.
  Future<void> pauseDetection() async {
    final c = _controller;
    if (c == null || !_streaming) return;
    _streaming = false;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    faces.value = const [];
    _tracker.reset();
  }

  Future<void> resumeDetection() async {
    if (_controller == null || _streaming || _disposed) return;
    await _startStream();
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _streaming) return;
    _streaming = true;
    _isDetecting = false;
    try {
      await c.startImageStream(_onFrame);
    } catch (e) {
      _streaming = false;
      debugPrint('Görüntü akışı başlatılamadı: $e');
    }
  }

  Future<void> _applyFlash(bool on) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    try {
      await c.setFlashMode(on ? FlashMode.torch : FlashMode.off);
    } catch (_) {
      // Ön kamerada flaş yok.
    }
  }

  Future<void> _teardown() async {
    final c = _controller;
    _controller = null;
    _streaming = false;
    faces.value = const [];
    _tracker.reset();
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  void _onFrame(CameraImage image) {
    // Kare atlama + kilit: AI yalnızca ~10–15 kare/sn çalışır, UI iş parçacığı serbest kalır.
    if (_isDetecting || !_streaming) return;
    final now = _clock.elapsedMilliseconds;
    if (now - _lastStartMs < _minIntervalMs) return;
    final detector = _detector;
    final desc = _description;
    if (detector == null || desc == null) return;

    _isDetecting = true;
    _lastStartMs = now;
    _detect(image, detector, desc, _generation);
  }

  Future<void> _detect(
    CameraImage image,
    FaceDetector detector,
    CameraDescription desc,
    int gen,
  ) async {
    final started = _clock.elapsedMilliseconds;
    try {
      final frame = InputImageFactory.fromCameraImage(
        image,
        sensorOrientation: desc.sensorOrientation,
        isFrontCamera: desc.lensDirection == CameraLensDirection.front,
      );
      if (frame == null) return;

      final detected = await detector.processImage(frame.image);
      if (gen != _generation || !_streaming || _disposed) return;

      final raws = [
        for (final f in detected)
          RawFace(frame.translator.toNormalized(f.boundingBox), f.trackingId),
      ];
      final now = _clock.elapsedMilliseconds;
      faces.value = _tracker.update(raws, now);

      _recordStats(
        now - started,
        faces.value.length,
        '${image.width}x${image.height} r${frame.translator.rotationDegrees}'
        '${frame.translator.isFrontCamera ? ' ön' : ' arka'}',
      );
    } catch (e) {
      debugPrint('Yüz tespiti hatası: $e');
    } finally {
      _isDetecting = false;
    }
  }

  void _recordStats(int latencyMs, int faceCount, String info) {
    _latencyEma =
        _latencyEma == 0 ? latencyMs.toDouble() : _latencyEma * 0.8 + latencyMs * 0.2;
    _frames++;
    final now = _clock.elapsedMilliseconds;
    if (now - _fpsWindowStart >= 1000) {
      _fps = (_frames * 1000 / (now - _fpsWindowStart)).round();
      _frames = 0;
      _fpsWindowStart = now;
    }
    stats.value = DetectionStats(
      fps: _fps,
      latencyMs: _latencyEma,
      faceCount: faceCount,
      frameInfo: info,
    );
  }

  void _onDispose() {
    _disposed = true;
    _generation++;
    final c = _controller;
    _controller = null;
    _streaming = false;
    final d = _detector;
    _detector = null;
    () async {
      try {
        if (c != null) {
          if (c.value.isStreamingImages) await c.stopImageStream();
          await c.dispose();
        }
      } catch (_) {}
      await d?.close();
    }();
    faces.dispose();
    stats.dispose();
  }
}

final cameraPipelineProvider =
    NotifierProvider<CameraPipelineNotifier, PipelineState>(
        CameraPipelineNotifier.new);
