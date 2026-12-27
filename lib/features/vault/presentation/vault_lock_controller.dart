import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../../core/security/vault_key_service.dart';
import '../../settings/presentation/settings_providers.dart';

enum VaultAuthMode {
  /// Cihaz biyometriği veya sistem PIN/desen kilidi kullanılır.
  systemAuth,

  /// Cihazda sistem kilidi tanımlı değilse uygulama içi PIN oluşturulmalı.
  needsPinSetup,

  /// Uygulama içi PIN ile doğrulama.
  appPin,
}

class VaultLockState {
  const VaultLockState({
    this.isUnlocked = false,
    this.isAuthenticating = false,
    this.mode = VaultAuthMode.systemAuth,
    this.errorMessage,
  });

  final bool isUnlocked;
  final bool isAuthenticating;
  final VaultAuthMode mode;
  final String? errorMessage;

  VaultLockState copyWith({
    bool? isUnlocked,
    bool? isAuthenticating,
    VaultAuthMode? mode,
    String? errorMessage,
    bool clearError = false,
  }) {
    return VaultLockState(
      isUnlocked: isUnlocked ?? this.isUnlocked,
      isAuthenticating: isAuthenticating ?? this.isAuthenticating,
      mode: mode ?? this.mode,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final vaultKeyServiceProvider = Provider<VaultKeyService>((ref) {
  return VaultKeyService();
});

/// Gizli Galeri kilidi (`local_auth` biyometrik + cihaz PIN/desen + yedek uygulama PIN'i).
/// Uygulama arka plana alındığında (`lock()`) otomatik olarak yeniden kilitlenir.
class VaultLockNotifier extends Notifier<VaultLockState> {
  final LocalAuthentication _localAuth = LocalAuthentication();

  @override
  VaultLockState build() {
    final lockEnabled = ref.watch(settingsProvider.select((s) => s.vaultLock));
    if (!lockEnabled) {
      return const VaultLockState(isUnlocked: true);
    }
    Future.microtask(_detectAuthMode);
    return const VaultLockState(isUnlocked: false);
  }

  Future<void> _detectAuthMode() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canBio = await _localAuth.canCheckBiometrics;
      if (supported || canBio) {
        state = state.copyWith(mode: VaultAuthMode.systemAuth, clearError: true);
        return;
      }
    } catch (_) {}

    final hasPin = await ref.read(vaultKeyServiceProvider).hasFallbackPin();
    state = state.copyWith(
      mode: hasPin ? VaultAuthMode.appPin : VaultAuthMode.needsPinSetup,
      clearError: true,
    );
  }

  /// Uygulama arka plana geçtiğinde veya kasadan çıkıldığında kilitle.
  void lock() {
    final lockEnabled = ref.read(settingsProvider).vaultLock;
    if (!lockEnabled) return;
    state = state.copyWith(
      isUnlocked: false,
      isAuthenticating: false,
      clearError: true,
    );
  }

  /// Sistem biyometriği / cihaz PIN'i ile doğrula.
  Future<bool> authenticateWithSystem() async {
    if (state.isAuthenticating) return false;
    state = state.copyWith(isAuthenticating: true, clearError: true);

    try {
      final supported = await _localAuth.isDeviceSupported();
      final canBio = await _localAuth.canCheckBiometrics;
      if (!supported && !canBio) {
        final hasPin = await ref.read(vaultKeyServiceProvider).hasFallbackPin();
        state = state.copyWith(
          isAuthenticating: false,
          mode: hasPin ? VaultAuthMode.appPin : VaultAuthMode.needsPinSetup,
        );
        return false;
      }

      final ok = await _localAuth.authenticate(
        localizedReason:
            'AnonimCam Gizli Galeri\'ye erişmek için kimliğinizi doğrulayın',
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      state = state.copyWith(
        isUnlocked: ok,
        isAuthenticating: false,
        errorMessage: ok ? null : 'Kimlik doğrulaması iptal edildi veya başarısız oldu',
      );
      return ok;
    } on LocalAuthException catch (e) {
      // Cihazda kayıtlı biyometrik/ekran kilidi yoksa uygulama içi PIN'e düş.
      final code = e.code;
      if (code == LocalAuthExceptionCode.noBiometricsEnrolled ||
          code == LocalAuthExceptionCode.noCredentialsSet ||
          code == LocalAuthExceptionCode.noBiometricHardware) {
        final hasPin = await ref.read(vaultKeyServiceProvider).hasFallbackPin();
        state = state.copyWith(
          isAuthenticating: false,
          mode: hasPin ? VaultAuthMode.appPin : VaultAuthMode.needsPinSetup,
          errorMessage: 'Cihaz kilidi bulunamadı; uygulama PIN\'i kullanın',
        );
        return false;
      }
      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: 'Doğrulama hatası: ${e.description ?? e.code.name}',
      );
      return false;
    } on PlatformException catch (e) {
      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: e.message ?? 'Doğrulama tamamlanamadı',
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: 'Doğrulama sırasında beklenmeyen bir hata oluştu',
      );
      return false;
    }
  }

  Future<bool> setupPinAndUnlock(String pin) async {
    if (pin.length < 4) {
      state = state.copyWith(errorMessage: 'PIN en az 4 haneli olmalıdır');
      return false;
    }
    await ref.read(vaultKeyServiceProvider).setFallbackPin(pin);
    state = state.copyWith(
      isUnlocked: true,
      mode: VaultAuthMode.appPin,
      clearError: true,
    );
    return true;
  }

  Future<bool> verifyPinAndUnlock(String pin) async {
    final ok = await ref.read(vaultKeyServiceProvider).verifyFallbackPin(pin);
    if (ok) {
      state = state.copyWith(isUnlocked: true, clearError: true);
    } else {
      state = state.copyWith(errorMessage: 'Hatalı PIN, tekrar deneyin');
    }
    return ok;
  }
}

final vaultLockProvider =
    NotifierProvider<VaultLockNotifier, VaultLockState>(VaultLockNotifier.new);
