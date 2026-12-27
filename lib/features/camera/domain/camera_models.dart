enum AnonymizeEffect {
  blur('Bulanık'),
  mosaic('Mozaik'),
  blackBox('Siyah Kutu'),
  mask('Maske');

  const AnonymizeEffect(this.label);
  final String label;
}

enum CaptureMode {
  photo('Fotoğraf'),
  video('Video');

  const CaptureMode(this.label);
  final String label;
}

class CameraUiState {
  const CameraUiState({
    this.mode = CaptureMode.photo,
    this.isProcessingPhoto = false,
    this.flashOn = false,
    this.isFrontCamera = false,
    this.effect = AnonymizeEffect.blur,
    this.intensity = 0.7,
    this.isRecording = false,
    this.disabledFaceIds = const <int>{},
    this.hudMessage,
  });

  final CaptureMode mode;
  final bool isProcessingPhoto;
  final bool flashOn;
  final bool isFrontCamera;
  final AnonymizeEffect effect;
  final double intensity; // 0.0 - 1.0
  final bool isRecording;

  /// Anonimleştirmesi kapatılmış (yüzü görünür) Tracking ID'ler.
  final Set<int> disabledFaceIds;

  /// Dokunma geri bildirimi (kısa süreli HUD mesajı).
  final String? hudMessage;

  bool isFaceAnonymized(int id) => !disabledFaceIds.contains(id);

  CameraUiState copyWith({
    CaptureMode? mode,
    bool? isProcessingPhoto,
    bool? flashOn,
    bool? isFrontCamera,
    AnonymizeEffect? effect,
    double? intensity,
    bool? isRecording,
    Set<int>? disabledFaceIds,
    String? hudMessage,
    bool clearHud = false,
  }) {
    return CameraUiState(
      mode: mode ?? this.mode,
      isProcessingPhoto: isProcessingPhoto ?? this.isProcessingPhoto,
      flashOn: flashOn ?? this.flashOn,
      isFrontCamera: isFrontCamera ?? this.isFrontCamera,
      effect: effect ?? this.effect,
      intensity: intensity ?? this.intensity,
      isRecording: isRecording ?? this.isRecording,
      disabledFaceIds: disabledFaceIds ?? this.disabledFaceIds,
      hudMessage: clearHud ? null : (hudMessage ?? this.hudMessage),
    );
  }
}
