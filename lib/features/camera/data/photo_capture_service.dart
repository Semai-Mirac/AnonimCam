import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../domain/camera_models.dart';
import '../domain/face_tracker.dart';
import '../domain/photo_face_merger.dart';
import 'photo_processing.dart';

class PhotoCaptureResult {
  const PhotoCaptureResult({
    required this.path,
    required this.regionCount,
    required this.stillFaceCount,
    required this.usedFallback,
  });
  final String path;
  final int regionCount;
  final int stillFaceCount;

  /// Fotoğraf üzerinde tespit çalışmadı; yalnızca canlı yüzler kullanıldı.
  final bool usedFallback;
}

/// Çekilen JPEG → yüksek doğruluklu tespit → efekt bake-in → sandbox'a kayıt.
/// Ağır işler (decode, efekt, encode) ayrı isolate'ta yapılır; UI donmaz.
abstract final class PhotoCaptureService {
  static Future<PhotoCaptureResult> process({
    required XFile shot,
    required Directory outDir,
    required List<TrackedFace> locked,
    required Set<int> disabledIds,
    required AnonymizeEffect effect,
    required double intensity,
    required bool isFrontCamera,
  }) async {
    final rawPath = shot.path;
    try {
      // 1. Fotoğrafta yüksek doğruluklu (accurate) tespit.
      var stillFaces = <Rect>[];
      var usedFallback = false;
      try {
        final prepared = await Isolate.run(
          () => prepareDetectionImage(PrepareRequest(
            path: rawPath,
            maxSide: 1280,
            nv21: Platform.isAndroid,
          )),
        );
        final detector = FaceDetector(
          options: FaceDetectorOptions(
            performanceMode: FaceDetectorMode.accurate,
            enableTracking: false,
            minFaceSize: 0.05,
          ),
        );
        try {
          final faces = await detector.processImage(
            InputImage.fromBytes(
              bytes: prepared.bytes,
              metadata: InputImageMetadata(
                size: Size(prepared.width.toDouble(), prepared.height.toDouble()),
                rotation: InputImageRotation.rotation0deg,
                format: Platform.isAndroid
                    ? InputImageFormat.nv21
                    : InputImageFormat.bgra8888,
                bytesPerRow:
                    Platform.isAndroid ? prepared.width : prepared.width * 4,
              ),
            ),
          );
          stillFaces = [
            for (final f in faces)
              FaceTracker.expand(
                Rect.fromLTRB(
                  f.boundingBox.left / prepared.width,
                  f.boundingBox.top / prepared.height,
                  f.boundingBox.right / prepared.width,
                  f.boundingBox.bottom / prepared.height,
                ),
                0.13,
              ),
          ];
        } finally {
          await detector.close();
        }
      } catch (e) {
        debugPrint('Fotoğraf yüz tespiti başarısız, canlı yüzler kullanılacak: $e');
        usedFallback = true;
      }

      // 2. Çekim anında kilitlenen durumla birleştir.
      final regions = PhotoFaceMerger.regionsToAnonymize(
        stillFaces: stillFaces,
        locked: locked,
        disabledIds: disabledIds,
        isFrontCamera: isFrontCamera,
      );

      // 3. Efektleri piksellere işle (isolate) ve kaydet.
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final outPath = '${outDir.path}/IMG_$stamp.jpg';
      final request = BakeRequest(
        path: rawPath,
        outPath: outPath,
        rects: [
          for (final r in regions) ...[r.left, r.top, r.right, r.bottom],
        ],
        effect: effect.index,
        intensity: intensity,
      );
      final result = await Isolate.run(() => bakeEffects(request));

      return PhotoCaptureResult(
        path: outPath,
        regionCount: result.regionCount,
        stillFaceCount: stillFaces.length,
        usedFallback: usedFallback,
      );
    } finally {
      // Anonimleştirilmemiş ham dosya cihazda kalmamalı.
      try {
        final f = File(rawPath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }
}
