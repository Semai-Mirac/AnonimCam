import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/glass_widgets.dart';
import '../vault_lock_controller.dart';

/// Gizli Galeri kilitliyken gösterilen biyometrik / PIN doğrulama kapısı.
class VaultLockGate extends ConsumerStatefulWidget {
  const VaultLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<VaultLockGate> createState() => _VaultLockGateState();
}

class _VaultLockGateState extends ConsumerState<VaultLockGate> {
  final TextEditingController _pinController = TextEditingController();
  bool _autoPrompted = false;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  void _maybeTriggerBiometric(VaultLockState lockState) {
    if (_autoPrompted ||
        lockState.isUnlocked ||
        lockState.isAuthenticating ||
        lockState.mode != VaultAuthMode.systemAuth) {
      return;
    }
    _autoPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(vaultLockProvider.notifier).authenticateWithSystem();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(vaultLockProvider);
    if (lockState.isUnlocked) {
      _autoPrompted = false;
      return widget.child;
    }

    _maybeTriggerBiometric(lockState);
    final notifier = ref.read(vaultLockProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        ),
        title: const Text('Gizli Galeri Kilidi'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: GlassContainer(
              borderColor: AppColors.emerald.withValues(alpha: 0.45),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.emerald.withValues(alpha: 0.14),
                      border: Border.all(
                        color: AppColors.emerald.withValues(alpha: 0.6),
                      ),
                    ),
                    child: const Icon(
                      Icons.lock_rounded,
                      color: AppColors.emerald,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'AES-256 Şifreli Kasa',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    switch (lockState.mode) {
                      VaultAuthMode.systemAuth =>
                        'Kasadaki şifreli fotoğraf ve videolara erişmek için '
                            'biyometrik doğrulama veya cihaz kilidinizi kullanın.',
                      VaultAuthMode.needsPinSetup =>
                        'Bu cihazda sistem kilidi tanımlı değil. Kasanızı korumak '
                            'için en az 4 haneli bir PIN belirleyin.',
                      VaultAuthMode.appPin =>
                        'Kasanın kilidini açmak için uygulama PIN kodunuzu girin.',
                    },
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (lockState.errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      lockState.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.recordRed,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (lockState.mode == VaultAuthMode.systemAuth)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.emerald,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: lockState.isAuthenticating
                            ? null
                            : notifier.authenticateWithSystem,
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: Text(
                          lockState.isAuthenticating
                              ? 'Doğrulanıyor…'
                              : 'Kilidi Aç',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    )
                  else ...[
                    TextField(
                      controller: _pinController,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        letterSpacing: 8,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: '••••',
                        filled: true,
                        fillColor: AppColors.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide:
                              const BorderSide(color: AppColors.glassBorder),
                        ),
                      ),
                      onSubmitted: (_) => _submitPin(lockState.mode, notifier),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.emerald,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () => _submitPin(lockState.mode, notifier),
                        child: Text(
                          lockState.mode == VaultAuthMode.needsPinSetup
                              ? 'PIN Kaydet ve Aç'
                              : 'Kilidi Aç',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submitPin(
    VaultAuthMode mode,
    VaultLockNotifier notifier,
  ) async {
    final pin = _pinController.text.trim();
    final ok = mode == VaultAuthMode.needsPinSetup
        ? await notifier.setupPinAndUnlock(pin)
        : await notifier.verifyPinAndUnlock(pin);
    if (!ok) {
      _pinController.clear();
    }
  }
}
