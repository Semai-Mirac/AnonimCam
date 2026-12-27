import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Akış tabanlı (chunked) AES-256-GCM şifreleme / çözme ve güvenli dosya imha servisi.
///
/// Dosya Biçimi (`ACAMVLT1` - 24 bayt başlık):
/// - [0..7]   : Sihirli imza `"ACAMVLT1"` (8 bayt)
/// - [8..11]  : Parça düz metin üst sınırı (`uint32 BE`, varsayılan 1 MiB)
/// - [12..19] : Dosyaya özgü rastgele 8 baytlık nonce öneki
/// - [20..23] : Bayraklar / Rezerve (`uint32 BE`, 0)
///
/// Her Parça (`chunkIndex = 0, 1, ...`):
/// - `uint32 BE` düz metin uzunluğu `L` (`0` ise sonlandırıcı işaret)
/// - `uint8` `isLast` bayrağı (`1` = son parça, `0` = devamı var)
/// - Nonce (12 bayt): `8B fileNoncePrefix || uint32 BE chunkIndex`
/// - AAD   (13 bayt): `"ACAMVLT1" || uint32 BE chunkIndex || uint8 isLast`
/// - Şifreli veri (`L` bayt) + GCM kimlik doğrulama etiketi (`16` bayt)
///
/// Bu yapı 1 GB+ videolarda dahi sabit (~2 MB) RAM kullanır ve parça sırası
/// değiştirme veya kırpma saldırılarını GCM AAD ile tespit eder.
abstract final class VaultCryptoService {
  static const List<int> magic = [
    0x41, 0x43, 0x41, 0x4D, 0x56, 0x4C, 0x54, 0x31, // "ACAMVLT1"
  ];
  static const int defaultChunkSize = 1024 * 1024; // 1 MiB
  static const int headerSize = 24;
  static const int gcmTagLength = 16;

  /// Küçük verileri (ör. kasa indeksi ve küçük resimler) bellekte AES-256-GCM ile şifreler.
  /// Çıktı: `"ACAMMEM1"(8B) || nonce(12B) || cipherText || mac(16B)`
  static Future<Uint8List> encryptBytes(
    Uint8List plain,
    Uint8List keyBytes,
  ) async {
    _checkKey(keyBytes);
    final algo = AesGcm.with256bits();
    final nonce = _randomBytes(12);
    final box = await algo.encrypt(
      plain,
      secretKey: SecretKey(keyBytes),
      nonce: nonce,
      aad: _memMagic,
    );
    final out = BytesBuilder(copy: false)
      ..add(_memMagic)
      ..add(nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return out.takeBytes();
  }

  /// `encryptBytes` ile şifrelenen küçük veriyi bellekte çözer.
  static Future<Uint8List> decryptBytes(
    Uint8List encrypted,
    Uint8List keyBytes,
  ) async {
    _checkKey(keyBytes);
    if (encrypted.length < 8 + 12 + gcmTagLength ||
        !_matchesPrefix(encrypted, _memMagic)) {
      throw const FormatException('Geçersiz şifreli veri başlığı');
    }
    final algo = AesGcm.with256bits();
    final nonce = Uint8List.sublistView(encrypted, 8, 20);
    final macStart = encrypted.length - gcmTagLength;
    final cipherText = Uint8List.sublistView(encrypted, 20, macStart);
    final mac = Mac(Uint8List.sublistView(encrypted, macStart));
    final clear = await algo.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: SecretKey(keyBytes),
      aad: _memMagic,
    );
    return Uint8List.fromList(clear);
  }

  /// Büyük fotoğraf veya video dosyasını ayrı bir `Isolate` üzerinde akış (chunk) tabanlı
  /// AES-256-GCM ile şifreleyerek `encryptedOutPath` konumuna yazar.
  static Future<void> encryptFile({
    required String plainInputPath,
    required String encryptedOutPath,
    required Uint8List keyBytes,
    int chunkSize = defaultChunkSize,
  }) async {
    _checkKey(keyBytes);
    final keyCopy = Uint8List.fromList(keyBytes);
    await Isolate.run(
      () => _encryptFileStream(plainInputPath, encryptedOutPath, keyCopy, chunkSize),
    );
  }

  /// Şifreli `.enc` dosyasını ayrı bir `Isolate` üzerinde akış tabanlı çözerek
  /// `plainOutPath` konumuna yazar.
  static Future<void> decryptFile({
    required String encryptedInputPath,
    required String plainOutPath,
    required Uint8List keyBytes,
  }) async {
    _checkKey(keyBytes);
    final keyCopy = Uint8List.fromList(keyBytes);
    await Isolate.run(
      () => _decryptFileStream(encryptedInputPath, plainOutPath, keyCopy),
    );
  }

  /// Küçük/orta boy şifreli dosyayı (ör. fotoğraf görüntüleme) diske hiç düz metin yazmadan
  /// doğrudan RAM'de çözer.
  static Future<Uint8List> decryptFileToMemory({
    required String encryptedInputPath,
    required Uint8List keyBytes,
  }) async {
    _checkKey(keyBytes);
    final keyCopy = Uint8List.fromList(keyBytes);
    return Isolate.run(
      () => _decryptFileToBytes(encryptedInputPath, keyCopy),
    );
  }

  /// Şifresiz geçici dosyayı silmeden önce içeriğini rastgele/sıfır baytlarla ezer ve kaldırır.
  static Future<void> secureDelete(String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    try {
      final len = await file.length();
      if (len > 0) {
        final raf = await file.open(mode: FileMode.writeOnlyAppend);
        try {
          // Çok büyük videolarda ilk ve son 1 MB + başlıkları ezmek hızlı ve etkilidir;
          // 16 MB altındaki tüm dosyalar baştan sona sıfırlanır.
          final wipeBlock = Uint8List(64 * 1024);
          if (len <= 16 * 1024 * 1024) {
            await raf.setPosition(0);
            var rem = len;
            while (rem > 0) {
              final n = rem < wipeBlock.length ? rem : wipeBlock.length;
              await raf.writeFrom(wipeBlock, 0, n);
              rem -= n;
            }
          } else {
            await raf.setPosition(0);
            for (var k = 0; k < 16; k++) {
              await raf.writeFrom(wipeBlock);
            }
            await raf.setPosition(len - 1024 * 1024);
            for (var k = 0; k < 16; k++) {
              await raf.writeFrom(wipeBlock);
            }
          }
          await raf.flush();
        } finally {
          await raf.close();
        }
      }
    } catch (_) {
      // Yazma kilidi olsa bile silme adımına geç.
    }
    try {
      await file.delete();
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Isolate içi akış (stream/chunk) uygulamaları
  // ---------------------------------------------------------------------------

  static const List<int> _memMagic = [
    0x41, 0x43, 0x41, 0x4D, 0x4D, 0x45, 0x4D, 0x31, // "ACAMMEM1"
  ];

  static Future<void> _encryptFileStream(
    String inPath,
    String outPath,
    Uint8List keyBytes,
    int chunkSize,
  ) async {
    final inFile = File(inPath);
    if (!inFile.existsSync()) {
      throw FileSystemException('Şifrelenecek dosya bulunamadı', inPath);
    }

    final partFile = File('$outPath.part');
    final algo = AesGcm.with256bits();
    final secretKey = SecretKey(keyBytes);
    final noncePrefix = _randomBytes(8);

    final totalLen = await inFile.length();
    final inRaf = await inFile.open(mode: FileMode.read);
    final outRaf = await partFile.open(mode: FileMode.write);

    try {
      // 24 bayt başlık
      final header = Uint8List(headerSize);
      header.setRange(0, 8, magic);
      final hbd = ByteData.sublistView(header);
      hbd.setUint32(8, chunkSize, Endian.big);
      header.setRange(12, 20, noncePrefix);
      hbd.setUint32(20, 0, Endian.big);
      await outRaf.writeFrom(header);

      if (totalLen == 0) {
        // Boş dosya durumu: tek bir 0 uzunluklu son parça
        await _writeEncryptedChunk(
          outRaf: outRaf,
          algo: algo,
          secretKey: secretKey,
          noncePrefix: noncePrefix,
          chunkIndex: 0,
          isLast: true,
          plainChunk: Uint8List(0),
        );
      } else {
        final buf = Uint8List(chunkSize);
        var remaining = totalLen;
        var chunkIndex = 0;

        while (remaining > 0) {
          final toRead = remaining < chunkSize ? remaining : chunkSize;
          var filled = 0;
          while (filled < toRead) {
            final r = await inRaf.readInto(buf, filled, toRead);
            if (r <= 0) break;
            filled += r;
          }
          remaining -= filled;
          final isLast = remaining <= 0;
          final view = Uint8List.sublistView(buf, 0, filled);

          await _writeEncryptedChunk(
            outRaf: outRaf,
            algo: algo,
            secretKey: secretKey,
            noncePrefix: noncePrefix,
            chunkIndex: chunkIndex,
            isLast: isLast,
            plainChunk: view,
          );
          chunkIndex++;
        }
      }

      await outRaf.flush();
    } catch (e) {
      await outRaf.close();
      await inRaf.close();
      if (partFile.existsSync()) partFile.deleteSync();
      rethrow;
    }

    await outRaf.close();
    await inRaf.close();
    final dst = File(outPath);
    if (dst.existsSync()) dst.deleteSync();
    partFile.renameSync(outPath);
  }

  static Future<void> _writeEncryptedChunk({
    required RandomAccessFile outRaf,
    required AesGcm algo,
    required SecretKey secretKey,
    required Uint8List noncePrefix,
    required int chunkIndex,
    required bool isLast,
    required Uint8List plainChunk,
  }) async {
    final nonce = _buildChunkNonce(noncePrefix, chunkIndex);
    final aad = _buildChunkAad(chunkIndex, isLast);
    final box = await algo.encrypt(
      plainChunk,
      secretKey: secretKey,
      nonce: nonce,
      aad: aad,
    );

    final prefix = Uint8List(5);
    ByteData.sublistView(prefix).setUint32(0, plainChunk.length, Endian.big);
    prefix[4] = isLast ? 1 : 0;

    await outRaf.writeFrom(prefix);
    await outRaf.writeFrom(box.cipherText);
    await outRaf.writeFrom(box.mac.bytes);
  }

  static Future<void> _decryptFileStream(
    String inPath,
    String outPath,
    Uint8List keyBytes,
  ) async {
    final inFile = File(inPath);
    if (!inFile.existsSync()) {
      throw FileSystemException('Şifreli dosya bulunamadı', inPath);
    }

    final partFile = File('$outPath.part');
    final inRaf = await inFile.open(mode: FileMode.read);
    final outRaf = await partFile.open(mode: FileMode.write);

    try {
      await _decryptIntoSink(
        inRaf: inRaf,
        keyBytes: keyBytes,
        onChunk: (clear) async {
          if (clear.isNotEmpty) {
            await outRaf.writeFrom(clear);
          }
        },
      );
      await outRaf.flush();
    } catch (e) {
      await outRaf.close();
      await inRaf.close();
      if (partFile.existsSync()) partFile.deleteSync();
      rethrow;
    }

    await outRaf.close();
    await inRaf.close();
    final dst = File(outPath);
    if (dst.existsSync()) dst.deleteSync();
    partFile.renameSync(outPath);
  }

  static Future<Uint8List> _decryptFileToBytes(
    String inPath,
    Uint8List keyBytes,
  ) async {
    final inFile = File(inPath);
    if (!inFile.existsSync()) {
      throw FileSystemException('Şifreli dosya bulunamadı', inPath);
    }
    final inRaf = await inFile.open(mode: FileMode.read);
    final builder = BytesBuilder(copy: false);
    try {
      await _decryptIntoSink(
        inRaf: inRaf,
        keyBytes: keyBytes,
        onChunk: (clear) async => builder.add(clear),
      );
    } finally {
      await inRaf.close();
    }
    return builder.takeBytes();
  }

  static Future<void> _decryptIntoSink({
    required RandomAccessFile inRaf,
    required Uint8List keyBytes,
    required Future<void> Function(List<int> clear) onChunk,
  }) async {
    final totalLen = await inRaf.length();
    if (totalLen < headerSize + 5 + gcmTagLength) {
      throw const FormatException('Şifreli dosya çok kısa veya bozuk');
    }

    final header = await inRaf.read(headerSize);
    if (!_matchesPrefix(header, magic)) {
      throw const FormatException('Bilinmeyen şifreli dosya imzası');
    }
    final hbd = ByteData.sublistView(header);
    final maxChunkSize = hbd.getUint32(8, Endian.big);
    if (maxChunkSize == 0 || maxChunkSize > 32 * 1024 * 1024) {
      throw const FormatException('Geçersiz parça boyutu');
    }
    final noncePrefix = Uint8List.sublistView(header, 12, 20);

    final algo = AesGcm.with256bits();
    final secretKey = SecretKey(keyBytes);
    var chunkIndex = 0;
    var sawLast = false;

    while (await inRaf.position() < totalLen) {
      if (sawLast) {
        throw const FormatException('Son parçadan sonra beklenmeyen veri');
      }
      final meta = await inRaf.read(5);
      if (meta.length < 5) {
        throw const FormatException('Eksik parça başlığı');
      }
      final plainLen = ByteData.sublistView(meta).getUint32(0, Endian.big);
      final isLast = meta[4] == 1;
      if (plainLen > maxChunkSize) {
        throw const FormatException('Parça boyutu üst sınırı aşıyor');
      }

      final payload = await inRaf.read(plainLen + gcmTagLength);
      if (payload.length < plainLen + gcmTagLength) {
        throw const FormatException('Eksik şifreli parça verisi (dosya yarım kalmış)');
      }

      final cipherView = Uint8List.sublistView(payload, 0, plainLen);
      final macView = Uint8List.sublistView(payload, plainLen, plainLen + gcmTagLength);

      final clear = await algo.decrypt(
        SecretBox(
          cipherView,
          nonce: _buildChunkNonce(noncePrefix, chunkIndex),
          mac: Mac(macView),
        ),
        secretKey: secretKey,
        aad: _buildChunkAad(chunkIndex, isLast),
      );
      await onChunk(clear);

      if (isLast) sawLast = true;
      chunkIndex++;
    }

    if (!sawLast) {
      throw const FormatException('Şifreli dosya sonlandırma etiketi eksik');
    }
  }

  static Uint8List _buildChunkNonce(Uint8List prefix8, int index) {
    final nonce = Uint8List(12);
    nonce.setRange(0, 8, prefix8);
    ByteData.sublistView(nonce).setUint32(8, index, Endian.big);
    return nonce;
  }

  static Uint8List _buildChunkAad(int index, bool isLast) {
    final aad = Uint8List(13);
    aad.setRange(0, 8, magic);
    ByteData.sublistView(aad).setUint32(8, index, Endian.big);
    aad[12] = isLast ? 1 : 0;
    return aad;
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  static bool _matchesPrefix(Uint8List data, List<int> prefix) {
    if (data.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (data[i] != prefix[i]) return false;
    }
    return true;
  }

  static void _checkKey(Uint8List keyBytes) {
    if (keyBytes.length != 32) {
      throw ArgumentError('AES-256 anahtarı tam 32 bayt olmalıdır');
    }
  }
}
