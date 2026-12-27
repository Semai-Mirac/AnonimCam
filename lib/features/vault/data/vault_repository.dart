import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../../core/security/exif_sanitizer.dart';
import '../../../core/security/vault_crypto_service.dart';
import '../../../core/security/vault_key_service.dart';
import '../domain/vault_models.dart';

/// AES-256-GCM şifreli yerel Gizli Galeri deposu.
///
/// - Diskteki tüm medya dosyaları `encrypted_vault/items/*.enc` altında şifrelidir.
/// - Küçük resimler `encrypted_vault/thumbs/*.thumb.enc` altında şifrelidir ve
///   yalnızca RAM'de çözülerek gösterilir.
/// - Kasa kataloğu (`index.enc`) da AES-256-GCM ile şifrelidir.
/// - Geçici (staging) düz dosyalar işlem sonunda `VaultCryptoService.secureDelete`
///   ile ezilerek silinir.
class VaultRepository {
  VaultRepository({VaultKeyService? keyService, Directory? overrideRootDir})
      : _keyService = keyService ?? VaultKeyService(),
        _overrideRootDir = overrideRootDir;

  final VaultKeyService _keyService;
  final Directory? _overrideRootDir;

  /// Bellek içi küçük resim önbelleği (uygulama arka plana geçince temizlenir).
  final Map<String, Uint8List> _thumbMemCache = {};

  void clearMemoryCache() => _thumbMemCache.clear();

  Future<Directory> _vaultRoot() async {
    final base = _overrideRootDir ?? await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/encrypted_vault');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<Directory> _itemsDir() async {
    final root = await _vaultRoot();
    final dir = Directory('${root.path}/items');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<Directory> _thumbsDir() async {
    final root = await _vaultRoot();
    final dir = Directory('${root.path}/thumbs');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// Video kaydı ve geçici dışa aktarma için izole geçici klasör.
  Future<Directory> stagingDir() async {
    final base = _overrideRootDir ?? await getTemporaryDirectory();
    final dir = Directory('${base.path}/vault_staging');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<File> _indexFile() async {
    final root = await _vaultRoot();
    return File('${root.path}/index.enc');
  }

  /// Önceki oturumdan veya yarıda kesilen bir kayıttan kalan tüm şifresiz
  /// `.part` / `staging` dosyalarını güvenli şekilde temizler.
  Future<void> cleanupOrphanStagingFiles() async {
    try {
      final st = await stagingDir();
      if (st.existsSync()) {
        for (final entity in st.listSync()) {
          if (entity is File) {
            await VaultCryptoService.secureDelete(entity.path);
          }
        }
      }
      final items = await _itemsDir();
      for (final entity in items.listSync()) {
        if (entity is File && entity.path.endsWith('.part')) {
          await VaultCryptoService.secureDelete(entity.path);
        }
      }
    } catch (_) {}
  }

  /// Faz 4A/4B'den kalmış düz `.jpg`/`.mp4` dosyaları varsa metadata'sını temizleyip
  /// şifreli kasaya taşır ve düz kopyalarını güvenli siler.
  Future<void> migrateLegacyPlainFilesIfAny() async {
    if (_overrideRootDir != null) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final legacyRoot = Directory('${docs.path}/vault');
      if (!legacyRoot.existsSync()) return;

      for (final sub in ['photos', 'videos']) {
        final dir = Directory('${legacyRoot.path}/$sub');
        if (!dir.existsSync()) continue;
        for (final f in dir.listSync().whereType<File>()) {
          final lower = f.path.toLowerCase();
          if (lower.endsWith('.jpg')) {
            await ingestPhoto(
              plainJpegPath: f.path,
              stripMetadata: true,
            );
          } else if (lower.endsWith('.mp4')) {
            await ingestVideo(
              plainMp4Path: f.path,
              durationMs: null,
              stripMetadata: true,
            );
          } else {
            await VaultCryptoService.secureDelete(f.path);
          }
        }
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
      try {
        legacyRoot.deleteSync(recursive: true);
      } catch (_) {}
    } catch (_) {}
  }

  /// Kasa kataloğunu şifresini çözerek yükler (en yeni öğe başta).
  Future<List<MediaItem>> loadItems() async {
    await migrateLegacyPlainFilesIfAny();
    final idxFile = await _indexFile();
    if (!idxFile.existsSync()) return const [];

    final key = await _keyService.getOrCreateMasterKey();
    final encBytes = await idxFile.readAsBytes();
    final plainBytes = await VaultCryptoService.decryptBytes(encBytes, key);
    final decoded = jsonDecode(utf8.decode(plainBytes));
    if (decoded is! List) return const [];

    final items = <MediaItem>[];
    for (final raw in decoded) {
      if (raw is Map<String, dynamic>) {
        final item = MediaItem.fromJson(raw);
        if (File(item.encryptedPath).existsSync()) {
          items.add(item);
        }
      }
    }
    items.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return items;
  }

  Future<void> _saveItems(List<MediaItem> items) async {
    final key = await _keyService.getOrCreateMasterKey();
    final jsonBytes = Uint8List.fromList(
      utf8.encode(jsonEncode([for (final m in items) m.toJson()])),
    );
    final enc = await VaultCryptoService.encryptBytes(jsonBytes, key);
    final idxFile = await _indexFile();
    final tmp = File('${idxFile.path}.tmp');
    await tmp.writeAsBytes(enc, flush: true);
    if (idxFile.existsSync()) await idxFile.delete();
    await tmp.rename(idxFile.path);
  }

  /// Anonimleştirilmiş düz JPEG fotoğrafı EXIF'ten arındırır, küçük resmini ve
  /// kendisini AES-256-GCM ile şifreler, ardından düz dosyayı güvenli siler.
  Future<MediaItem> ingestPhoto({
    required String plainJpegPath,
    required bool stripMetadata,
  }) async {
    try {
      if (stripMetadata) {
        await MetadataSanitizer.sanitizeJpegFile(plainJpegPath);
      }

      final key = await _keyService.getOrCreateMasterKey();
      final uid = _newUid();
      final itemsDir = await _itemsDir();
      final thumbsDir = await _thumbsDir();

      final encPath = '${itemsDir.path}/IMG_$uid.enc';
      final thumbPath = '${thumbsDir.path}/IMG_$uid.thumb.enc';

      // Küçük resim üret ve bellekte şifrele (diske hiç şifresiz küçük resim yazılmaz)
      String? savedThumbPath;
      try {
        final srcBytes = await File(plainJpegPath).readAsBytes();
        final decoded = img.decodeJpg(srcBytes);
        if (decoded != null) {
          final thumbImg = img.copyResize(decoded, width: 320);
          thumbImg.exif = img.ExifData();
          final rawThumb = MetadataSanitizer.stripJpegBytes(
            img.encodeJpg(thumbImg, quality: 78),
          );
          final encThumb = await VaultCryptoService.encryptBytes(rawThumb, key);
          await File(thumbPath).writeAsBytes(encThumb, flush: true);
          _thumbMemCache[uid] = rawThumb;
          savedThumbPath = thumbPath;
        }
      } catch (_) {}

      await VaultCryptoService.encryptFile(
        plainInputPath: plainJpegPath,
        encryptedOutPath: encPath,
        keyBytes: key,
      );

      final now = DateTime.now();
      final item = MediaItem(
        id: uid.hashCode & 0x7fffffff,
        uid: uid,
        title: 'Fotoğraf ${_formatStamp(now)}',
        encryptedPath: encPath,
        encryptedThumbPath: savedThumbPath,
        isVideo: false,
        createdAtMs: now.millisecondsSinceEpoch,
      );

      final existing = await _loadRawListOrEmpty();
      await _saveItems([item, ...existing]);
      return item;
    } finally {
      await VaultCryptoService.secureDelete(plainJpegPath);
    }
  }

  /// Anonimleştirilmiş düz MP4 videoyu metadata kutularından arındırır,
  /// akış tabanlı AES-256-GCM ile şifreler ve düz geçici MP4'ü güvenli siler.
  Future<MediaItem> ingestVideo({
    required String plainMp4Path,
    required int? durationMs,
    required bool stripMetadata,
  }) async {
    try {
      if (stripMetadata) {
        await MetadataSanitizer.sanitizeMp4File(plainMp4Path);
      }

      final key = await _keyService.getOrCreateMasterKey();
      final uid = _newUid();
      final itemsDir = await _itemsDir();
      final encPath = '${itemsDir.path}/VID_$uid.enc';

      await VaultCryptoService.encryptFile(
        plainInputPath: plainMp4Path,
        encryptedOutPath: encPath,
        keyBytes: key,
      );

      final now = DateTime.now();
      final item = MediaItem(
        id: uid.hashCode & 0x7fffffff,
        uid: uid,
        title: 'Video ${_formatStamp(now)}',
        encryptedPath: encPath,
        isVideo: true,
        durationMs: durationMs,
        createdAtMs: now.millisecondsSinceEpoch,
      );

      final existing = await _loadRawListOrEmpty();
      await _saveItems([item, ...existing]);
      return item;
    } finally {
      await VaultCryptoService.secureDelete(plainMp4Path);
    }
  }

  /// Fotoğraf küçük resmini RAM'de çözerek döndürür.
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async {
    final cached = _thumbMemCache[item.uid];
    if (cached != null) return cached;
    final path = item.encryptedThumbPath;
    if (path == null || !File(path).existsSync()) return null;

    final key = await _keyService.getOrCreateMasterKey();
    final enc = await File(path).readAsBytes();
    final clear = await VaultCryptoService.decryptBytes(enc, key);
    _thumbMemCache[item.uid] = clear;
    return clear;
  }

  /// Tam çözünürlüklü fotoğrafı diske hiç yazmadan doğrudan bellekte (RAM) çözer.
  Future<Uint8List> decryptPhotoToMemory(MediaItem item) async {
    final key = await _keyService.getOrCreateMasterKey();
    return VaultCryptoService.decryptFileToMemory(
      encryptedInputPath: item.encryptedPath,
      keyBytes: key,
    );
  }

  /// Video oynatma veya dışa aktarma/paylaşma için öğeyi geçici staging dosyasına
  /// akış tabanlı çözer ve metadata temizliğini bir kez daha doğrular.
  Future<File> materializeCleanTempCopy(MediaItem item) async {
    final key = await _keyService.getOrCreateMasterKey();
    final st = await stagingDir();
    final outFile = File('${st.path}/${item.exportFileName}');
    if (outFile.existsSync()) {
      await VaultCryptoService.secureDelete(outFile.path);
    }

    await VaultCryptoService.decryptFile(
      encryptedInputPath: item.encryptedPath,
      plainOutPath: outFile.path,
      keyBytes: key,
    );

    // Dışarı çıkacak kopyada hiçbir EXIF / QuickTime / GPS etiketi bulunmadığını garanti et.
    if (item.isVideo) {
      await MetadataSanitizer.sanitizeMp4File(outFile.path);
    } else {
      await MetadataSanitizer.sanitizeJpegFile(outFile.path);
    }
    return outFile;
  }

  Future<void> updateFavorite(int id, bool isFavorite) async {
    final list = await _loadRawListOrEmpty();
    final updated = [
      for (final m in list)
        if (m.id == id) m.copyWith(isFavorite: isFavorite) else m,
    ];
    await _saveItems(updated);
  }

  Future<void> deleteItems(Set<int> ids) async {
    final list = await _loadRawListOrEmpty();
    final keep = <MediaItem>[];
    for (final m in list) {
      if (ids.contains(m.id)) {
        _thumbMemCache.remove(m.uid);
        await VaultCryptoService.secureDelete(m.encryptedPath);
        if (m.encryptedThumbPath != null) {
          await VaultCryptoService.secureDelete(m.encryptedThumbPath!);
        }
      } else {
        keep.add(m);
      }
    }
    await _saveItems(keep);
  }

  Future<List<MediaItem>> _loadRawListOrEmpty() async {
    try {
      final idxFile = await _indexFile();
      if (!idxFile.existsSync()) return const [];
      final key = await _keyService.getOrCreateMasterKey();
      final plain =
          await VaultCryptoService.decryptBytes(await idxFile.readAsBytes(), key);
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! List) return const [];
      return [
        for (final r in decoded)
          if (r is Map<String, dynamic>) MediaItem.fromJson(r),
      ];
    } catch (_) {
      return const [];
    }
  }

  static String _newUid() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final rnd = Random.secure().nextInt(0x7fffffff).toRadixString(16).padLeft(8, '0');
    return '${ts}_$rnd';
  }

  static String _formatStamp(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}.${two(dt.month)} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }
}
