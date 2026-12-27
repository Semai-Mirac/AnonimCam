import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/camera_models.dart';

class CameraUiNotifier extends Notifier<CameraUiState> {
  Timer? _hudTimer;

  @override
  CameraUiState build() {
    ref.onDispose(() => _hudTimer?.cancel());
    return const CameraUiState();
  }

  void toggleFlash() => state = state.copyWith(flashOn: !state.flashOn);

  void toggleCamera() => state = state.copyWith(
        isFrontCamera: !state.isFrontCamera,
        flashOn: false,
      );

  void setEffect(AnonymizeEffect e) => state = state.copyWith(effect: e);
  void setIntensity(double v) =>
      state = state.copyWith(intensity: v.clamp(0.0, 1.0));
  void toggleRecording() =>
      state = state.copyWith(isRecording: !state.isRecording);
  void setRecording(bool v) => state = state.copyWith(isRecording: v);
  void setMode(CaptureMode m) => state = state.copyWith(mode: m);
  void setProcessing(bool v) => state = state.copyWith(isProcessingPhoto: v);

  /// Kısa süreli HUD mesajı.
  void showMessage(String text) {
    state = state.copyWith(hudMessage: text);
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 2200), () {
      state = state.copyWith(clearHud: true);
    });
  }

  /// Tracking ID için anonimleştirmeyi aç/kapat ve kısa HUD geri bildirimi göster.
  void toggleFace(int id) {
    final next = {...state.disabledFaceIds};
    if (!next.add(id)) next.remove(id);
    final anonymized = !next.contains(id);
    state = state.copyWith(disabledFaceIds: next);
    showMessage(
      anonymized ? 'Yüz ${id.abs()} gizlendi' : 'Yüz ${id.abs()} görünür',
    );
  }
}

final cameraUiProvider =
    NotifierProvider<CameraUiNotifier, CameraUiState>(CameraUiNotifier.new);
