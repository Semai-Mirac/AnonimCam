import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../core/security/vault_crypto_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/glass_widgets.dart';
import '../domain/vault_models.dart';
import 'vault_providers.dart';

/// Şifreli MP4 videoyu izole geçici alana akış tabanlı çözerek oynatan ekran.
/// Ekran kapatıldığında veya uygulama arka plana geçtiğinde geçici dosya
/// `VaultCryptoService.secureDelete` ile anında ezilerek silinir.
class VideoViewerScreen extends ConsumerStatefulWidget {
  const VideoViewerScreen({super.key, required this.item});

  final MediaItem item;

  @override
  ConsumerState<VideoViewerScreen> createState() => _VideoViewerScreenState();
}

class _VideoViewerScreenState extends ConsumerState<VideoViewerScreen>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  File? _tempVideoFile;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prepareAndPlay();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _teardownAndWipe();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      // Arka plana geçerken düz video dosyasını derhal sil ve oynatıcıyı kapat.
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _prepareAndPlay() async {
    try {
      final cleanTemp = await ref
          .read(vaultRepositoryProvider)
          .materializeCleanTempCopy(widget.item);
      if (!mounted) {
        await VaultCryptoService.secureDelete(cleanTemp.path);
        return;
      }
      _tempVideoFile = cleanTemp;
      final c = VideoPlayerController.file(cleanTemp);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        await VaultCryptoService.secureDelete(cleanTemp.path);
        return;
      }
      c.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _controller = c);
      await c.play();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Video çözülemedi veya oynatılamadı: $e');
      }
    }
  }

  Future<void> _teardownAndWipe() async {
    final c = _controller;
    _controller = null;
    final f = _tempVideoFile;
    _tempVideoFile = null;
    try {
      await c?.pause();
      await c?.dispose();
    } catch (_) {}
    if (f != null) {
      await VaultCryptoService.secureDelete(f.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveItem = ref.watch(vaultProvider.select((s) {
      for (final m in s.items) {
        if (m.id == widget.item.id) return m;
      }
      return widget.item;
    }));
    final notifier = ref.read(vaultProvider.notifier);
    final c = _controller;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: _error != null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.recordRed),
                    ),
                  )
                : (c == null || !c.value.isInitialized)
                    ? const CircularProgressIndicator(color: AppColors.emerald)
                    : GestureDetector(
                        onTap: () =>
                            c.value.isPlaying ? c.pause() : c.play(),
                        child: AspectRatio(
                          aspectRatio: c.value.aspectRatio,
                          child: VideoPlayer(c),
                        ),
                      ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon:
                            const Icon(Icons.close_rounded, color: Colors.white),
                      ),
                      const Spacer(),
                      const EmeraldPillBadge(
                        label: 'AES-256 • Metadata Temiz',
                        icon: Icons.verified_user_rounded,
                      ),
                      IconButton(
                        tooltip: 'Favori',
                        onPressed: () => notifier.toggleFavorite(liveItem.id),
                        icon: Icon(
                          liveItem.isFavorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: liveItem.isFavorite
                              ? AppColors.recordRed
                              : Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (c != null && c.value.isInitialized)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: VideoProgressIndicator(
                        c,
                        allowScrubbing: true,
                        colors: const VideoProgressColors(
                          playedColor: AppColors.emerald,
                          bufferedColor: Colors.white24,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                  GlassContainer(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    borderRadius: 22,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        if (c != null && c.value.isInitialized)
                          IconButton(
                            onPressed: () =>
                                c.value.isPlaying ? c.pause() : c.play(),
                            icon: Icon(
                              c.value.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                          ),
                        IconButton(
                          tooltip: 'Paylaş',
                          onPressed: () async {
                            final msg = await notifier.shareItems([liveItem]);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(msg)),
                            );
                          },
                          icon: const Icon(Icons.ios_share_rounded),
                        ),
                        IconButton(
                          tooltip: 'Dışa Aktar',
                          onPressed: () async {
                            final msg = await notifier.exportItems([liveItem]);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(msg)),
                            );
                          },
                          icon: const Icon(Icons.file_download_outlined),
                        ),
                        IconButton(
                          tooltip: 'Sil',
                          onPressed: () async {
                            await _teardownAndWipe();
                            await notifier.deleteSingle(liveItem.id);
                            if (context.mounted) Navigator.of(context).pop();
                          },
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: AppColors.recordRed),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
