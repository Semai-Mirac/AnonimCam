import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/glass_widgets.dart';
import '../domain/vault_models.dart';
import 'vault_providers.dart';

/// Şifreli fotoğrafı diske hiç yazmadan doğrudan RAM'de çözerek gösteren
/// tam ekran görüntüleyici (iki parmakla yakınlaştırma + paylaş/dışa aktar/sil).
class PhotoViewerScreen extends ConsumerStatefulWidget {
  const PhotoViewerScreen({super.key, required this.item});

  final MediaItem item;

  @override
  ConsumerState<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<PhotoViewerScreen> {
  Future<Uint8List>? _photoFuture;

  @override
  void initState() {
    super.initState();
    _photoFuture =
        ref.read(vaultRepositoryProvider).decryptPhotoToMemory(widget.item);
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

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List>(
            future: _photoFuture,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(color: AppColors.emerald),
                );
              }
              final bytes = snap.data;
              if (bytes == null || snap.hasError) {
                return const Center(
                  child: Icon(
                    Icons.broken_image_rounded,
                    color: AppColors.textSecondary,
                    size: 64,
                  ),
                );
              }
              return InteractiveViewer(
                minScale: 1,
                maxScale: 12,
                child: Center(
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              );
            },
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
                        label: 'AES-256 • EXIF Temiz',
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
                  GlassContainer(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    borderRadius: 22,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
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
