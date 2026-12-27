import 'dart:io';
import 'dart:typed_data';

/// Cihaz içi ikili (binary) JPEG EXIF/XMP ve MP4 ISO-BMFF metadata temizleyici.
///
/// - JPEG: APP1..APP15 (EXIF, GPS, XMP, MakerNote, ICC) ve COM segmentlerini
///   piksel verisini yeniden sıkıştırmadan fiziksel olarak söker.
/// - MP4: `mdat` gövdesini RAM'e yüklemeden (`RandomAccessFile` üzerinden yerinde)
///   `mvhd` / `tkhd` / `mdhd` oluşturma ve değiştirme tarihlerini sıfırlar;
///   `udta`, `meta`, `uuid`, `loci`, `©xyz` (`com.apple.quicktime.*`, GPS, cihaz modeli)
///   kutularını aynı uzunlukta sıfırlanmış `free` kutusuna dönüştürür (böylece
///   `stco`/`co64` ofsetleri bozulmaz ve 1 GB video bile birkaç milisaniyede temizlenir).
abstract final class MetadataSanitizer {
  /// JPEG bayt dizisinden tüm APP1..APP15 ve COM metadata bloklarını söker.
  static Uint8List stripJpegBytes(Uint8List input) {
    if (input.length < 4 || input[0] != 0xFF || input[1] != 0xD8) {
      return input;
    }

    final out = BytesBuilder(copy: false);
    out.addByte(0xFF);
    out.addByte(0xD8); // SOI

    var i = 2;
    while (i < input.length) {
      if (input[i] != 0xFF) {
        // Beklenmeyen bayt -> kalan sıkıştırılmış akışı koru
        out.add(Uint8List.sublistView(input, i));
        break;
      }

      // Dolgu 0xFF baytlarını atla
      while (i < input.length && input[i] == 0xFF) {
        i++;
      }
      if (i >= input.length) break;

      final marker = input[i++];

      // EOI (0xD9) veya SOS (0xDA - sıkıştırılmış görüntü verisi başlangıcı)
      if (marker == 0xD9) {
        out.addByte(0xFF);
        out.addByte(0xD9);
        break;
      }
      if (marker == 0xDA) {
        out.addByte(0xFF);
        out.addByte(0xDA);
        out.add(Uint8List.sublistView(input, i));
        break;
      }

      // Uzunluk alanı olmayan tekil işaretçiler (RST0..RST7, TEM)
      if ((marker >= 0xD0 && marker <= 0xD7) || marker == 0x01) {
        out.addByte(0xFF);
        out.addByte(marker);
        continue;
      }

      if (i + 1 >= input.length) break;
      final segLen = (input[i] << 8) | input[i + 1];
      if (segLen < 2 || i + segLen > input.length) {
        // Bozuk segment uzunluğu -> geri kalanı olduğu gibi ekle
        out.addByte(0xFF);
        out.addByte(marker);
        out.add(Uint8List.sublistView(input, i));
        break;
      }

      // APP1..APP15 (0xE1..0xEF) ve COM (0xFE) tamamen çıkarılır.
      // APP0 (0xE0 - standart JFIF yoğunluk başlığı) korunur.
      final shouldStrip =
          (marker >= 0xE1 && marker <= 0xEF) || marker == 0xFE;
      if (!shouldStrip) {
        out.addByte(0xFF);
        out.addByte(marker);
        out.add(Uint8List.sublistView(input, i, i + segLen));
      }
      i += segLen;
    }

    return out.takeBytes();
  }

  /// Diskteki JPEG dosyasının tüm EXIF/XMP/yorum etiketlerini temizler.
  static Future<void> sanitizeJpegFile(String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    final raw = await file.readAsBytes();
    final clean = stripJpegBytes(raw);
    if (clean.length != raw.length) {
      await file.writeAsBytes(clean, flush: true);
    }
  }

  /// MP4 / MOV dosyasındaki konum, cihaz modeli, QuickTime etiketleri ve
  /// oluşturulma zamanlarını yerinde (in-place) sıfırlar.
  static Future<void> sanitizeMp4File(String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    final raf = await file.open(mode: FileMode.append);
    try {
      final length = await raf.length();
      await _scrubBoxes(raf, 0, length, depth: 0);
      await raf.flush();
    } finally {
      await raf.close();
    }
  }

  static const Set<String> _containerBoxes = {
    'moov',
    'trak',
    'mdia',
    'minf',
    'dinf',
    'stbl',
    'edts',
  };

  /// Tamamen sıfırlanıp `free` dolgu kutusuna çevrilecek hassas metadata kutuları.
  static const Set<String> _sensitiveBoxes = {
    'udta',
    'meta',
    'uuid',
    'loci',
    '©xyz',
    'Ilst',
    'ilst',
    'XMP_',
  };

  /// İçinde `creation_time` ve `modification_time` barındıran ISO-BMFF başlık kutuları.
  static const Set<String> _timestampBoxes = {
    'mvhd',
    'tkhd',
    'mdhd',
  };

  static Future<void> _scrubBoxes(
    RandomAccessFile raf,
    int start,
    int end, {
    required int depth,
  }) async {
    if (depth > 8) return;
    var offset = start;
    final header = Uint8List(16);

    while (offset + 8 <= end) {
      await raf.setPosition(offset);
      final read = await raf.readInto(header, 0, (end - offset).clamp(0, 16));
      if (read < 8) break;

      final bd = ByteData.sublistView(header);
      var boxSize = bd.getUint32(0);
      final type = String.fromCharCodes(header.sublist(4, 8));
      var headerSize = 8;

      if (boxSize == 1) {
        if (read < 16) break;
        boxSize = bd.getUint64(8);
        headerSize = 16;
      } else if (boxSize == 0) {
        boxSize = end - offset;
      }

      if (boxSize < headerSize || offset + boxSize > end) {
        break;
      }

      if (_sensitiveBoxes.contains(type)) {
        await _convertToFreeBox(raf, offset, boxSize, headerSize);
      } else if (_timestampBoxes.contains(type)) {
        await _zeroFullBoxTimestamps(raf, offset + headerSize, offset + boxSize);
      } else if (_containerBoxes.contains(type)) {
        await _scrubBoxes(
          raf,
          offset + headerSize,
          offset + boxSize,
          depth: depth + 1,
        );
      }

      offset += boxSize;
    }
  }

  /// Kutunun türünü `free` yapar ve tüm veri baytlarını 0x00 ile ezer.
  static Future<void> _convertToFreeBox(
    RandomAccessFile raf,
    int offset,
    int boxSize,
    int headerSize,
  ) async {
    // Tür alanı her zaman offset + 4 adresindedir (`free` = 0x66, 0x72, 0x65, 0x65).
    await raf.setPosition(offset + 4);
    await raf.writeFrom(const [0x66, 0x72, 0x65, 0x65]);

    var remaining = boxSize - headerSize;
    await raf.setPosition(offset + headerSize);
    final zeros = Uint8List(remaining.clamp(0, 64 * 1024));
    while (remaining > 0) {
      final chunk = remaining < zeros.length ? remaining : zeros.length;
      await raf.writeFrom(zeros, 0, chunk);
      remaining -= chunk;
    }
  }

  /// `mvhd`, `tkhd`, `mdhd` içindeki `creation_time` ve `modification_time` alanlarını 0 yapar.
  static Future<void> _zeroFullBoxTimestamps(
    RandomAccessFile raf,
    int payloadStart,
    int boxEnd,
  ) async {
    if (payloadStart + 12 > boxEnd) return;
    await raf.setPosition(payloadStart);
    final versionByte = await raf.readByte();
    if (versionByte == 1) {
      // Version 1: 1B version + 3B flags + 8B creation_time + 8B modification_time
      if (payloadStart + 20 > boxEnd) return;
      await raf.setPosition(payloadStart + 4);
      await raf.writeFrom(Uint8List(16));
    } else if (versionByte == 0) {
      // Version 0: 1B version + 3B flags + 4B creation_time + 4B modification_time
      await raf.setPosition(payloadStart + 4);
      await raf.writeFrom(Uint8List(8));
    }
  }
}
