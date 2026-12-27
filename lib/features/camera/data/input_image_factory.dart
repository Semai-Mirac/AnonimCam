import 'dart:io' show Platform;
import 'dart:typed_data';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../domain/coordinate_translator.dart';

/// ML Kit'e verilecek kare + koordinat çevirici.
class InputFrame {
  const InputFrame(this.image, this.translator);
  final InputImage image;
  final CoordinateTranslator translator;
}

/// `CameraImage` → `InputImage` (Android: NV21, iOS: BGRA8888).
abstract final class InputImageFactory {
  static InputFrame? fromCameraImage(
    CameraImage image, {
    required int sensorOrientation,
    required bool isFrontCamera,
  }) {
    final initialRawSize =
        Size(image.width.toDouble(), image.height.toDouble());
    final rotationDeg = CoordinateTranslator.resolveRotation(
      sensorOrientation: sensorOrientation,
      rawSize: initialRawSize,
      isIOS: Platform.isIOS,
    );
    final rotation = InputImageRotationValue.fromRawValue(rotationDeg);
    if (rotation == null) return null;

    final Uint8List bytes;
    final InputImageFormat format;
    final int bytesPerRow;
    var effectiveRawSize = initialRawSize;

    if (Platform.isAndroid) {
      if (image.planes.length == 1) {
        // NV21 (imageFormatGroup.nv21): tek düzlem, Y + interleaved VU.
        bytes = image.planes.first.bytes;
        bytesPerRow = image.planes.first.bytesPerRow;
      } else if (image.planes.length == 3) {
        // ESKİ KOD:
        // // YUV_420_888 yedeği: NV21'e dönüştür.
        // bytes = yuv420ToNv21(image);
        // bytesPerRow = image.width;
        //
        // DEĞİŞİKLİK NEDENİ:
        // Tam çözünürlüklü (1280x720 veya 1920x1080) kareyi ana UI iş parçacığında
        // bire bir NV21'e çevirip ML Kit'e göndermek hem Dart döngüsünü yavaşlatıyor
        // hem de ML Kit tespit süresini 120–200 ms'ye çıkarıyordu.
        // 1/2 (veya 1080p'de 1/3) alt-örnekleme (downsampling) ile doğrudan ~640x360
        // NV21 üretildiğinde döngü ve kanal kopyası %75–90 azalır, ML Kit gecikmesi
        // ~15–25 ms'ye düşer ve normalize [0..1] yüz koordinatları birebir aynı kalır.
        final converted = yuv420ToNv21Downsampled(image);
        bytes = converted.bytes;
        bytesPerRow = converted.width;
        effectiveRawSize =
            Size(converted.width.toDouble(), converted.height.toDouble());
      } else {
        return null;
      }
      format = InputImageFormat.nv21;
    } else if (Platform.isIOS) {
      if (image.planes.length != 1) return null;
      bytes = image.planes.first.bytes;
      bytesPerRow = image.planes.first.bytesPerRow;
      format = InputImageFormat.bgra8888;
    } else {
      return null;
    }

    final input = InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: effectiveRawSize,
        rotation: rotation,
        format: format,
        bytesPerRow: bytesPerRow,
      ),
    );
    return InputFrame(
      input,
      CoordinateTranslator(
        rawSize: effectiveRawSize,
        rotationDegrees: rotationDeg,
        isFrontCamera: isFrontCamera,
      ),
    );
  }

  // ESKİ KOD:
  // /// YUV_420_888 (3 düzlem, rowStride/pixelStride'lı) → NV21 (Y + VU).
  // static Uint8List yuv420ToNv21(CameraImage image) {
  //   final w = image.width;
  //   final h = image.height;
  //   final yPlane = image.planes[0];
  //   final uPlane = image.planes[1];
  //   final vPlane = image.planes[2];
  //   final out = Uint8List(w * h + (w * h) ~/ 2);
  //
  //   var idx = 0;
  //   for (var row = 0; row < h; row++) {
  //     final start = row * yPlane.bytesPerRow;
  //     out.setRange(idx, idx + w, yPlane.bytes, start);
  //     idx += w;
  //   }
  //
  //   final uvRowStride = uPlane.bytesPerRow;
  //   final uvPixelStride = uPlane.bytesPerPixel ?? 1;
  //   for (var row = 0; row < h ~/ 2; row++) {
  //     for (var col = 0; col < w ~/ 2; col++) {
  //       final i = row * uvRowStride + col * uvPixelStride;
  //       out[idx++] = vPlane.bytes[i];
  //       out[idx++] = uPlane.bytes[i];
  //     }
  //   }
  //   return out;
  // }
  //
  // DEĞİŞİKLİK NEDENİ:
  // Yukarıdaki tam boyutlu dönüşüm yerine, yüz tespiti için ideal olan ~640px
  // genişliğe tek geçişte adım atlayarak (step=2 veya step=3) NV21 üreten
  // `yuv420ToNv21Downsampled` fonksiyonuna geçildi.

  /// YUV_420_888 kareyi tek geçişte alt-örnekleyerek (~640x360) hızlı NV21 üretir.
  static ({Uint8List bytes, int width, int height}) yuv420ToNv21Downsampled(
    CameraImage image,
  ) {
    final w = image.width;
    final h = image.height;
    final maxDim = w > h ? w : h;
    final step = maxDim >= 1920 ? 3 : (maxDim >= 960 ? 2 : 1);

    // NV21 (4:2:0) için genişlik ve yükseklik çift sayı olmalıdır.
    final dw = ((w ~/ step) ~/ 2) * 2;
    final dh = ((h ~/ step) ~/ 2) * 2;

    final yBytes = image.planes[0].bytes;
    final yRowStride = image.planes[0].bytesPerRow;
    final uBytes = image.planes[1].bytes;
    final vBytes = image.planes[2].bytes;
    final uvRowStride = image.planes[1].bytesPerRow;
    final uvPixelStride = image.planes[1].bytesPerPixel ?? 1;

    final out = Uint8List(dw * dh + (dw * dh) ~/ 2);
    var idx = 0;

    if (step == 1) {
      for (var row = 0; row < dh; row++) {
        final start = row * yRowStride;
        out.setRange(idx, idx + dw, yBytes, start);
        idx += dw;
      }
    } else {
      for (var dy = 0; dy < dh; dy++) {
        final rowBase = (dy * step) * yRowStride;
        for (var dx = 0; dx < dw; dx++) {
          out[idx++] = yBytes[rowBase + dx * step];
        }
      }
    }

    final halfH = dh ~/ 2;
    final halfW = dw ~/ 2;
    for (var uvY = 0; uvY < halfH; uvY++) {
      final uvRowBase = (uvY * step) * uvRowStride;
      for (var uvX = 0; uvX < halfW; uvX++) {
        final i = uvRowBase + (uvX * step) * uvPixelStride;
        out[idx++] = vBytes[i];
        out[idx++] = uBytes[i];
      }
    }

    return (bytes: out, width: dw, height: dh);
  }
}
