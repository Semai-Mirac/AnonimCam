import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/glass_widgets.dart';
import '../domain/app_settings.dart';
import 'settings_providers.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        ),
        title: const Text('Ayarlar'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Section(
              title: 'Yüz Tespiti',
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<DetectionMode>(
                  showSelectedIcon: false,
                  segments: [
                    for (final m in DetectionMode.values)
                      ButtonSegment(
                        value: m,
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(m.label),
                        ),
                      ),
                  ],
                  selected: {s.detectionMode},
                  onSelectionChanged: (v) => n.setDetectionMode(v.first),
                  style: SegmentedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    selectedForegroundColor: AppColors.emerald,
                    selectedBackgroundColor:
                        AppColors.emerald.withValues(alpha: 0.18),
                    side: const BorderSide(color: AppColors.glassBorder),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            _Section(
              title: 'Kayıt Kalitesi',
              child: Column(
                children: [
                  for (final q in RecordingQuality.values)
                    _QualityTile(
                      quality: q,
                      selected: s.quality == q,
                      onTap: () => n.setQuality(q),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _Section(
              title: 'Gizlilik',
              child: Column(
                children: [
                  StatusSwitch(
                    title: 'Otomatik EXIF Silme',
                    subtitle: 'Konum ve cihaz bilgisi kaydedilmez',
                    value: s.autoExifRemoval,
                    onChanged: n.setAutoExifRemoval,
                  ),
                  const Divider(color: AppColors.glassBorder, height: 24),
                  StatusSwitch(
                    title: 'Şifreli Galeri Kilidi (PIN / Biyometrik)',
                    value: s.vaultLock,
                    onChanged: n.setVaultLock,
                  ),
                  const Divider(color: AppColors.glassBorder, height: 24),
                  StatusSwitch(
                    title: 'Ses Anonimleştirme',
                    subtitle: 'Kayıttaki ses değiştirilir',
                    value: s.audioAnonymization,
                    onChanged: n.setAudioAnonymization,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _Section(
              title: 'Geliştirici',
              child: StatusSwitch(
                title: 'Performans Göstergesi',
                subtitle: 'FPS ve yüz tespiti gecikmesi (ms)',
                value: s.debugHud,
                onChanged: n.setDebugHud,
              ),
            ),
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _showPrivacyPolicySheet(context),
              child: GlassContainer(
                borderColor: AppColors.emerald.withValues(alpha: 0.5),
                child: Row(
                  children: [
                    const Icon(Icons.shield_rounded,
                        color: AppColors.emerald, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '%100 Cihaz İçi İşleme • Hiçbir veri buluta gönderilmez',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Gizlilik Politikasını görüntülemek için dokunun',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: AppColors.textSecondary),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPrivacyPolicySheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.verified_user_rounded,
                        color: AppColors.emerald),
                    const SizedBox(width: 8),
                    Expanded(
                      child:
                          Text('Gizlilik Politikası', style: t.titleMedium),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '• Sıfır Veri Toplama: AnonimCam hiçbir kişisel veriyi, yüz haritasını, '
                  'ses kaydını, fotoğrafı veya videoyu sunuculara göndermez, toplamaz '
                  've üçüncü taraflarla paylaşmaz. Yayın sürümünde internet izni yoktur.\n\n'
                  '• Kamera ve Mikrofon İzinleri: Yalnızca canlı yüz maskeleme ve isteğe '
                  'bağlı ses perdesi değiştirme için cihaz içinde anlık kullanılır.\n\n'
                  '• Konum ve Metadata Temizliği: Uygulama konum izni istemez; çekilen '
                  'fotoğraf ve videolardaki GPS, cihaz modeli ve tarih etiketlerini siler.\n\n'
                  '• Şifreli Yerel Kasa: Tüm medyalar genel galeriye düşmeden uygulama '
                  'içinde AES-256-GCM ile şifrelenir ve anahtarlar Keystore / Keychain '
                  'üzerinde korunur.',
                  style: t.bodyMedium,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({
    required this.quality,
    required this.selected,
    required this.onTap,
  });

  final RecordingQuality quality;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? AppColors.emerald : AppColors.textSecondary,
            ),
            const SizedBox(width: 12),
            Text(
              quality.label,
              style: TextStyle(
                color: selected ? AppColors.emerald : AppColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
