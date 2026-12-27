import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// Düşük depolama alanı koruması ve temizlenmiş dosya dışa aktarma köprüsü.
abstract final class SystemIoBridge {
  static const MethodChannel _channel =
      MethodChannel('com.anonimcam.anonimcam/system_io');

  /// Fotoğraf çekimi için gereken en az boş alan (35 MB).
  static const int minPhotoFreeBytes = 35 * 1024 * 1024;

  /// Video kaydı başlatmak için gereken en az boş alan (120 MB).
  static const int minVideoStartFreeBytes = 120 * 1024 * 1024;

  /// Kayıt sırasında otomatik güvenli durdurma eşiği (45 MB).
  static const int minVideoContinueFreeBytes = 45 * 1024 * 1024;

  /// Verilen dizindeki kullanılabilir bayt miktarını döndürür (bilinmiyorsa null).
  static Future<int?> getAvailableBytes(String path) async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      final res = await _channel.invokeMethod<int>(
        'getAvailableBytes',
        {'path': path},
      );
      return res;
    } catch (_) {
      return null;
    }
  }

  /// Yeterli boş alan varsa `true`, düşükse `false` döndürür.
  static Future<bool> hasEnoughSpace(String path, int requiredBytes) async {
    final available = await getAvailableBytes(path);
    if (available == null) return true;
    return available >= requiredBytes;
  }

  /// Metadata'sı temizlenmiş kopyayı cihazın İndirilenler / Dosyalar alanına aktarır.
  static Future<String> exportCleanFile({
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    final res = await _channel.invokeMethod<String>('exportFile', {
      'sourcePath': sourcePath,
      'fileName': fileName,
      'mimeType': mimeType,
    });
    return res ?? fileName;
  }
}
