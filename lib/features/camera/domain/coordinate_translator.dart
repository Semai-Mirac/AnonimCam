import 'dart:ui';

/// ML Kit (upright görüntü pikselleri) → önizleme normalize koordinatları [0..1].
///
/// Varsayımlar:
/// - Uygulama portrait'e kilitli (cihaz yönü sabit, rotation compensation = 0).
/// - ML Kit `boundingBox` değerlerini, döndürülmüş (dik) görüntü koordinatlarında verir.
/// - Ön kamera önizlemesi aynalıdır; ML Kit sonucu aynalanmamıştır → X ekseni çevrilir.
class CoordinateTranslator {
  const CoordinateTranslator({
    required this.rawSize,
    required this.rotationDegrees,
    required this.isFrontCamera,
  });

  /// Kameradan gelen ham karenin boyutu (CameraImage.width/height).
  final Size rawSize;

  /// ML Kit'e verilen döndürme (0/90/180/270).
  final int rotationDegrees;
  final bool isFrontCamera;

  /// ML Kit'in koordinat verdiği dik görüntü boyutu.
  Size get uprightSize {
    final swap = rotationDegrees == 90 || rotationDegrees == 270;
    return swap ? Size(rawSize.height, rawSize.width) : rawSize;
  }

  /// ML Kit dikdörtgenini önizleme uzayında normalize eder (ön kamerada aynalar).
  Rect toNormalized(Rect r) {
    final u = uprightSize;
    var left = r.left / u.width;
    var right = r.right / u.width;
    final top = r.top / u.height;
    final bottom = r.bottom / u.height;
    if (isFrontCamera) {
      final l = 1.0 - right;
      final rr = 1.0 - left;
      left = l;
      right = rr;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// ML Kit'e verilecek döndürme açısı.
  ///
  /// Android: kareler sensör yönünde (genelde yatay) gelir → `sensorOrientation`.
  /// iOS: kamera eklentisi kareleri çoğunlukla zaten dik (height > width) verir → 0.
  /// Cihaz portrait'e kilitli olduğundan cihaz yönü telafisi 0'dır
  /// (ön: (sensor + 0) % 360, arka: (sensor - 0 + 360) % 360).
  static int resolveRotation({
    required int sensorOrientation,
    required Size rawSize,
    required bool isIOS,
  }) {
    if (isIOS && rawSize.height > rawSize.width) return 0;
    return sensorOrientation % 360;
  }
}
