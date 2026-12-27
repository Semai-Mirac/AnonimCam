import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/app_settings.dart';

/// Ayarların tek doğruluk kaynağı. Canlı Vizör de buradan okur.
class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => const AppSettings();

  void setDetectionMode(DetectionMode v) =>
      state = state.copyWith(detectionMode: v);
  void setQuality(RecordingQuality v) => state = state.copyWith(quality: v);
  void setAutoExifRemoval(bool v) =>
      state = state.copyWith(autoExifRemoval: v);
  void setVaultLock(bool v) => state = state.copyWith(vaultLock: v);
  void setAudioAnonymization(bool v) =>
      state = state.copyWith(audioAnonymization: v);
  void setDebugHud(bool v) => state = state.copyWith(debugHud: v);
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
