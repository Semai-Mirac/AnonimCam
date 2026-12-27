import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../domain/face_tracker.dart';

class NativeRecordingInfo {
  const NativeRecordingInfo({
    required this.textureId,
    required this.width,
    required this.height,
    required this.fps,
    required this.audioEnabled,
  });

  final int textureId;
  final int width;
  final int height;
  final int fps;
  final bool audioEnabled;
}

class NativeRecordingResult {
  const NativeRecordingResult({
    required this.path,
    required this.width,
    required this.height,
    required this.fps,
    required this.durationMs,
  });

  final String path;
  final int width;
  final int height;
  final int fps;
  final int durationMs;
}

/// Android (`CameraX` + `OpenGL ES` + `MediaCodec/MediaMuxer`) ve
/// iOS (`AVFoundation` + `CoreImage/Metal` + `AVAssetWriter`) native video kayit hatti
/// ile MethodChannel / EventChannel sozlesmesi.
class NativeVideoRecorder {
  NativeVideoRecorder();

  static const MethodChannel _method =
      MethodChannel('com.anonimcam.anonimcam/video_recorder');
  static const EventChannel _events =
      EventChannel('com.anonimcam.anonimcam/video_recorder_events');

  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  Stream<List<TrackedFace>> get faceEvents {
    if (!isSupported) return const Stream.empty();
    return _events.receiveBroadcastStream().map((event) {
      if (event is! Map || event['type'] != 'faces') {
        return const <TrackedFace>[];
      }
      final raw = event['faces'];
      if (raw is! List) return const <TrackedFace>[];
      return [
        for (final item in raw)
          if (item is Map)
            TrackedFace(
              id: (item['id'] as num).toInt(),
              rect: Rect.fromLTRB(
                (item['left'] as num).toDouble(),
                (item['top'] as num).toDouble(),
                (item['right'] as num).toDouble(),
                (item['bottom'] as num).toDouble(),
              ),
              isStale: (item['isStale'] as bool?) ?? false,
            ),
      ];
    });
  }

  Future<NativeRecordingInfo> startRecording({
    required String outputPath,
    required int width,
    required int height,
    required int fps,
    required bool isFrontCamera,
    required int effect,
    required double intensity,
    required List<int> disabledIds,
    required bool highAccuracy,
    bool enableAudio = true,
    bool audioAnonymization = false,
  }) async {
    final res = await _method.invokeMapMethod<String, dynamic>(
      'startRecording',
      {
        'outputPath': outputPath,
        'width': width,
        'height': height,
        'fps': fps,
        'isFrontCamera': isFrontCamera,
        'effect': effect,
        'intensity': intensity,
        'disabledIds': disabledIds,
        'highAccuracy': highAccuracy,
        'enableAudio': enableAudio,
        'audioAnonymization': audioAnonymization,
      },
    );
    if (res == null) {
      throw PlatformException(
        code: 'NULL_RESULT',
        message: 'Native kayit baslatma sonucu bos dondu',
      );
    }
    return NativeRecordingInfo(
      textureId: (res['textureId'] as num?)?.toInt() ?? -1,
      width: (res['width'] as num).toInt(),
      height: (res['height'] as num).toInt(),
      fps: (res['fps'] as num).toInt(),
      audioEnabled: (res['audioEnabled'] as bool?) ?? false,
    );
  }

  Future<NativeRecordingResult> stopRecording() async {
    final res = await _method.invokeMapMethod<String, dynamic>('stopRecording');
    if (res == null) {
      throw PlatformException(
        code: 'NULL_RESULT',
        message: 'Native kayit durdurma sonucu bos dondu',
      );
    }
    return NativeRecordingResult(
      path: res['path'] as String,
      width: (res['width'] as num).toInt(),
      height: (res['height'] as num).toInt(),
      fps: (res['fps'] as num).toInt(),
      durationMs: (res['durationMs'] as num).toInt(),
    );
  }

  /// Normalize [left, top, right, bottom] kutularini thread-safe olarak shader'a aktarir.
  /// `null` gonderilirse native ML Kit tespitine geri donulur.
  Future<void> updateFaces(List<Rect>? rects) async {
    if (!isSupported) return;
    await _method.invokeMethod<void>('updateFaces', {
      'faces': rects == null
          ? null
          : [
              for (final r in rects) [r.left, r.top, r.right, r.bottom],
            ],
    });
  }

  Future<void> setEffect(int effect) async {
    if (!isSupported) return;
    await _method.invokeMethod<void>('setEffect', {'effect': effect});
  }

  Future<void> setIntensity(double intensity) async {
    if (!isSupported) return;
    await _method.invokeMethod<void>('setIntensity', {'intensity': intensity});
  }

  Future<void> setDisabledFaces(List<int> ids) async {
    if (!isSupported) return;
    await _method.invokeMethod<void>('setDisabledFaces', {'disabledIds': ids});
  }

  Future<void> setAudioAnonymization(bool enabled) async {
    if (!isSupported) return;
    await _method
        .invokeMethod<void>('setAudioAnonymization', {'enabled': enabled});
  }
}
