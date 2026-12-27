enum VaultFilter {
  all('Tümü'),
  videos('Videolar'),
  photos('Fotoğraflar'),
  favorites('Favoriler');

  const VaultFilter(this.label);
  final String label;
}

class MediaItem {
  const MediaItem({
    required this.id,
    required this.uid,
    required this.title,
    required this.encryptedPath,
    required this.isVideo,
    required this.createdAtMs,
    this.encryptedThumbPath,
    this.durationMs,
    this.isFavorite = false,
  });

  final int id;
  final String uid;
  final String title;

  /// Uygulama sandbox'ındaki AES-256-GCM şifreli `.enc` dosya yolu.
  final String encryptedPath;

  /// Fotoğraflar için şifreli küçük resim (`.thumb.enc`) yolu.
  final String? encryptedThumbPath;
  final bool isVideo;
  final int? durationMs;
  final int createdAtMs;
  final bool isFavorite;

  /// Video kartlarında gösterilecek `dd:ss` süre etiketi.
  String? get formattedDuration {
    if (!isVideo || durationMs == null) return null;
    final totalSec = (durationMs! / 1000).round().clamp(0, 359999);
    final mm = (totalSec ~/ 60).toString().padLeft(2, '0');
    final ss = (totalSec % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  String get exportFileName {
    final ext = isVideo ? 'mp4' : 'jpg';
    final prefix = isVideo ? 'ANON_VID' : 'ANON_IMG';
    return '${prefix}_$uid.$ext';
  }

  String get mimeType => isVideo ? 'video/mp4' : 'image/jpeg';

  MediaItem copyWith({bool? isFavorite, String? title}) => MediaItem(
        id: id,
        uid: uid,
        title: title ?? this.title,
        encryptedPath: encryptedPath,
        encryptedThumbPath: encryptedThumbPath,
        isVideo: isVideo,
        durationMs: durationMs,
        createdAtMs: createdAtMs,
        isFavorite: isFavorite ?? this.isFavorite,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'uid': uid,
        'title': title,
        'encryptedPath': encryptedPath,
        'encryptedThumbPath': encryptedThumbPath,
        'isVideo': isVideo,
        'durationMs': durationMs,
        'createdAtMs': createdAtMs,
        'isFavorite': isFavorite,
      };

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    final uid = json['uid'] as String;
    return MediaItem(
      id: (json['id'] as num?)?.toInt() ?? (uid.hashCode & 0x7fffffff),
      uid: uid,
      title: json['title'] as String? ?? uid,
      encryptedPath: json['encryptedPath'] as String,
      encryptedThumbPath: json['encryptedThumbPath'] as String?,
      isVideo: (json['isVideo'] as bool?) ?? false,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      isFavorite: (json['isFavorite'] as bool?) ?? false,
    );
  }
}
