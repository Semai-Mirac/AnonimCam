import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anonimcam/core/security/exif_sanitizer.dart';
import 'package:anonimcam/core/security/vault_crypto_service.dart';
import 'package:anonimcam/core/security/vault_key_service.dart';
import 'package:anonimcam/features/vault/data/vault_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _FakeKeyService extends VaultKeyService {
  final Uint8List _fixedKey =
      Uint8List.fromList(List<int>.generate(32, (i) => (i * 7 + 13) & 0xff));
  String? _pin;

  @override
  Future<Uint8List> getOrCreateMasterKey() async => _fixedKey;

  @override
  Future<bool> hasFallbackPin() async => _pin != null;

  @override
  Future<void> setFallbackPin(String pin) async => _pin = pin;

  @override
  Future<bool> verifyFallbackPin(String pin) async => _pin == pin;
}

Uint8List _mp4Box(String type, List<int> payload) {
  final total = 8 + payload.length;
  final out = Uint8List(total);
  ByteData.sublistView(out).setUint32(0, total, Endian.big);
  out.setRange(4, 8, ascii.encode(type));
  out.setRange(8, total, payload);
  return out;
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('anonimcam_vault_sec_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('MetadataSanitizer', () {
    test('JPEG APP1 (EXIF/GPS) ve COM segmentlerini fiziksel olarak söker', () {
      final image = img.Image(width: 64, height: 64);
      for (final p in image) {
        p
          ..r = 120
          ..g = 180
          ..b = 90;
      }
      final baseJpg = img.encodeJpg(image, quality: 90);

      // SOI (FF D8) sonrasına sahte APP1 EXIF/GPS ve COM blokları enjekte et
      final fakeExifPayload =
          ascii.encode('Exif\x00\x00GPSLatitude=39.925533;Model=Pixel9Pro');
      final app1Len = fakeExifPayload.length + 2;
      final fakeComPayload = ascii.encode('SecretDeviceSerial12345');
      final comLen = fakeComPayload.length + 2;

      final dirty = BytesBuilder()
        ..add([0xFF, 0xD8])
        ..add([0xFF, 0xE1, (app1Len >> 8) & 0xFF, app1Len & 0xFF])
        ..add(fakeExifPayload)
        ..add([0xFF, 0xFE, (comLen >> 8) & 0xFF, comLen & 0xFF])
        ..add(fakeComPayload)
        ..add(Uint8List.sublistView(baseJpg, 2));

      final dirtyBytes = dirty.toBytes();
      expect(latin1.decode(dirtyBytes).contains('GPSLatitude'), isTrue);
      expect(latin1.decode(dirtyBytes).contains('SecretDeviceSerial'), isTrue);

      final cleanBytes = MetadataSanitizer.stripJpegBytes(dirtyBytes);
      final cleanText = latin1.decode(cleanBytes);
      expect(cleanText.contains('GPSLatitude'), isFalse);
      expect(cleanText.contains('Pixel9Pro'), isFalse);
      expect(cleanText.contains('SecretDeviceSerial'), isFalse);

      // Görüntü hala geçerli bir JPEG olarak çözülebilmeli
      final decoded = img.decodeJpg(cleanBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 64);
      expect(decoded.height, 64);
    });

    test(
        'MP4 mvhd zaman damgalarını sıfırlar ve udta/QuickTime konum kutusunu free yapar',
        () async {
      final ftyp = _mp4Box('ftyp', ascii.encode('isom\x00\x00\x02\x00isommp42'));

      // Version 0 mvhd: 1B ver(0) + 3B flags + 4B creation + 4B modification + 8B rest
      final mvhdPayload = Uint8List(20);
      ByteData.sublistView(mvhdPayload)
        ..setUint32(4, 0xDEADBEEF, Endian.big)
        ..setUint32(8, 0xCAFEBABE, Endian.big);
      final mvhd = _mp4Box('mvhd', mvhdPayload);

      final udta = _mp4Box(
        'udta',
        ascii.encode('+41.0082+028.9784/com.apple.quicktime.model=iPhone16Pro'),
      );
      final moov = _mp4Box('moov', [...mvhd, ...udta]);
      final mdat = _mp4Box('mdat', [1, 2, 3, 4, 5, 6, 7, 8]);

      final mp4Path = '${tempDir.path}/sample.mp4';
      final originalBytes = Uint8List.fromList([...ftyp, ...moov, ...mdat]);
      await File(mp4Path).writeAsBytes(originalBytes);

      await MetadataSanitizer.sanitizeMp4File(mp4Path);

      final scrubbed = await File(mp4Path).readAsBytes();
      // Boyut değişmemeli (stco/co64 ofset bütünlüğü)
      expect(scrubbed.length, originalBytes.length);

      final text = latin1.decode(scrubbed);
      expect(text.contains('41.0082'), isFalse);
      expect(text.contains('com.apple.quicktime'), isFalse);
      expect(text.contains('iPhone16Pro'), isFalse);
      expect(text.contains('udta'), isFalse);
      expect(text.contains('free'), isTrue);

      // mdat yükü dokunulmadan korunmalı
      expect(
        scrubbed.sublist(scrubbed.length - 8),
        [1, 2, 3, 4, 5, 6, 7, 8],
      );

      // mvhd creation_time ve modification_time 0 olmalı
      final mvhdStart = ftyp.length + 8; // moov header (8) sonrası mvhd başlar
      final bd = ByteData.sublistView(scrubbed);
      expect(bd.getUint32(mvhdStart + 8 + 4, Endian.big), 0);
      expect(bd.getUint32(mvhdStart + 8 + 8, Endian.big), 0);
    });
  });

  group('VaultCryptoService & VaultRepository (AES-256-GCM)', () {
    test('Çok parçalı (chunked) dosya şifreleme/çözme ve bozulma tespiti',
        () async {
      final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      // 3.5 parça oluşturacak şekilde 140 KB veri ve 40 KB parça boyutu
      final plainData =
          Uint8List.fromList(List<int>.generate(140 * 1024, (i) => i % 251));
      final plainPath = '${tempDir.path}/video_raw.bin';
      final encPath = '${tempDir.path}/video.enc';
      final decPath = '${tempDir.path}/video_out.bin';

      await File(plainPath).writeAsBytes(plainData);
      await VaultCryptoService.encryptFile(
        plainInputPath: plainPath,
        encryptedOutPath: encPath,
        keyBytes: key,
        chunkSize: 40 * 1024,
      );

      final encBytes = await File(encPath).readAsBytes();
      expect(ascii.decode(encBytes.sublist(0, 8)), 'ACAMVLT1');

      await VaultCryptoService.decryptFile(
        encryptedInputPath: encPath,
        plainOutPath: decPath,
        keyBytes: key,
      );
      expect(await File(decPath).readAsBytes(), plainData);

      // Yanlış anahtarla çözme reddedilmeli
      final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => 99));
      await expectLater(
        VaultCryptoService.decryptFile(
          encryptedInputPath: encPath,
          plainOutPath: '${tempDir.path}/bad.bin',
          keyBytes: wrongKey,
        ),
        throwsA(anything),
      );

      // secureDelete düz dosyayı kaldırmalı
      await VaultCryptoService.secureDelete(plainPath);
      expect(File(plainPath).existsSync(), isFalse);
    });

    test(
        'VaultRepository düz JPEG ve MP4 dosyalarını şifreler, düz kopyaları siler',
        () async {
      final repo = VaultRepository(
        keyService: _FakeKeyService(),
        overrideRootDir: tempDir,
      );

      final im = img.Image(width: 80, height: 80);
      final plainJpgPath = '${tempDir.path}/raw_shot.jpg';
      await File(plainJpgPath).writeAsBytes(img.encodeJpg(im));

      final savedPhoto = await repo.ingestPhoto(
        plainJpegPath: plainJpgPath,
        stripMetadata: true,
      );

      // Düz kaynak dosya silinmiş olmalı; kasadaki dosya JPEG imzasıyla başlamamalı
      expect(File(plainJpgPath).existsSync(), isFalse);
      final diskBytes = await File(savedPhoto.encryptedPath).readAsBytes();
      expect(diskBytes[0] == 0xFF && diskBytes[1] == 0xD8, isFalse);
      expect(ascii.decode(diskBytes.sublist(0, 8)), 'ACAMVLT1');

      // RAM'de çözülen fotoğraf geçerli bir JPEG olmalı
      final clearPhoto = await repo.decryptPhotoToMemory(savedPhoto);
      expect(clearPhoto[0], 0xFF);
      expect(clearPhoto[1], 0xD8);

      final loaded = await repo.loadItems();
      expect(loaded.length, 1);
      expect(loaded.single.uid, savedPhoto.uid);
    });
  });
}
