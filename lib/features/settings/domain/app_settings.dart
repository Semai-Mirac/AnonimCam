enum DetectionMode {
  speed('Hız Odaklı'),
  accuracy('Yüksek Doğruluk');

  const DetectionMode(this.label);
  final String label;
}

enum RecordingQuality {
  hd30('720p • 30fps'),
  fhd30('1080p • 30fps'),
  fhd60('1080p • 60fps');

  const RecordingQuality(this.label);
  final String label;
}

class AppSettings {
  const AppSettings({
    this.detectionMode = DetectionMode.speed,
    this.quality = RecordingQuality.fhd30,
    this.autoExifRemoval = true,
    this.vaultLock = true,
    this.audioAnonymization = false,
    // ESKİ KOD:
    // this.debugHud = true,
    //
    // DEĞİŞİKLİK NEDENİ:
    // Mağaza (Play Store / tam sürüm) kullanıcı deneyiminde vizör üzerinde
    // geliştirici FPS/ms katmanının varsayılan olarak kapalı açılması için `false`
    // yapıldı (Ayarlar > Geliştirici altından istenildiğinde yine açılabilir).
    this.debugHud = false,
  });

  final DetectionMode detectionMode;
  final RecordingQuality quality;
  final bool autoExifRemoval;
  final bool vaultLock;
  final bool audioAnonymization;

  /// FPS / tespit gecikmesi göstergesi (geliştirici).
  final bool debugHud;

  AppSettings copyWith({
    DetectionMode? detectionMode,
    RecordingQuality? quality,
    bool? autoExifRemoval,
    bool? vaultLock,
    bool? audioAnonymization,
    bool? debugHud,
  }) {
    return AppSettings(
      detectionMode: detectionMode ?? this.detectionMode,
      quality: quality ?? this.quality,
      autoExifRemoval: autoExifRemoval ?? this.autoExifRemoval,
      vaultLock: vaultLock ?? this.vaultLock,
      audioAnonymization: audioAnonymization ?? this.audioAnonymization,
      debugHud: debugHud ?? this.debugHud,
    );
  }
}
