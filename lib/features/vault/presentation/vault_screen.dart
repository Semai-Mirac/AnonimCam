import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/glass_widgets.dart';
import '../domain/vault_models.dart';
import 'photo_viewer_screen.dart';
import 'vault_lock_controller.dart';
import 'vault_providers.dart';
import 'video_viewer_screen.dart';
import 'widgets/vault_lock_gate.dart';

class VaultScreen extends ConsumerStatefulWidget {
  const VaultScreen({super.key});

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Arka plana geçildiğinde kasayı tekrar kilitle ve RAM önbelleğini temizle.
      ref.read(vaultLockProvider.notifier).lock();
      ref.read(vaultRepositoryProvider).clearMemoryCache();
      ref.read(vaultRepositoryProvider).cleanupOrphanStagingFiles();
    }
  }

  @override
  Widget build(BuildContext context) {
    final selecting = ref.watch(vaultProvider.select((s) => s.selecting));
    final working = ref.watch(vaultProvider.select((s) => s.isWorking));

    return VaultLockGate(
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              const Column(
                children: [
                  _Header(),
                  _FilterTabs(),
                  Expanded(child: _MediaGrid()),
                ],
              ),
              if (working)
                const ColoredBox(
                  color: Colors.black54,
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.emerald),
                  ),
                ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  offset: selecting ? Offset.zero : const Offset(0, 1.6),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: selecting ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !selecting,
                      child: const _SelectionBar(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final searching = ref.watch(vaultProvider.select((s) => s.searching));
    final selecting = ref.watch(vaultProvider.select((s) => s.selecting));
    final n = ref.read(vaultProvider.notifier);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: () {
              ref.read(vaultLockProvider.notifier).lock();
              context.pop();
            },
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          ),
          Expanded(
            child: searching
                ? TextField(
                    autofocus: true,
                    onChanged: n.setQuery,
                    decoration: const InputDecoration(
                      hintText: 'Galeride ara…',
                      border: InputBorder.none,
                    ),
                  )
                : Row(
                    children: [
                      const _LockedShield(),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Gizli Galeri',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 3),
                            const EmeraldPillBadge(
                              label: 'EXIF Temizlendi',
                              icon: Icons.verified_user_rounded,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          IconButton(
            onPressed: n.toggleSearch,
            icon: Icon(searching ? Icons.close_rounded : Icons.search_rounded),
          ),
          TextButton(
            onPressed: n.toggleSelectionMode,
            child: Text(
              selecting ? 'İptal' : 'Seç',
              style: const TextStyle(
                  color: AppColors.emerald, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _LockedShield extends StatelessWidget {
  const _LockedShield();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 34,
      height: 34,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.shield_rounded, color: AppColors.emerald, size: 34),
          Icon(Icons.lock_rounded, color: AppColors.background, size: 15),
        ],
      ),
    );
  }
}

class _FilterTabs extends ConsumerWidget {
  const _FilterTabs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(vaultProvider.select((s) => s.filter));
    return SizedBox(
      height: 52,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        scrollDirection: Axis.horizontal,
        itemCount: VaultFilter.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final f = VaultFilter.values[i];
          final sel = f == current;
          return GestureDetector(
            onTap: () => ref.read(vaultProvider.notifier).setFilter(f),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: sel
                    ? AppColors.emerald.withValues(alpha: 0.2)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: sel ? AppColors.emerald : AppColors.glassBorder,
                ),
              ),
              child: Text(
                f.label,
                style: TextStyle(
                  color: sel ? AppColors.emerald : AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MediaGrid extends ConsumerWidget {
  const _MediaGrid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(vaultProvider);
    if (state.isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.emerald),
      );
    }
    final items = state.visibleItems;
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'Şifreli kasada bu görünümde öğe yok',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(6, 4, 6, state.selecting ? 90 : 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return _MediaTile(
          item: item,
          selecting: state.selecting,
          selected: state.selectedIds.contains(item.id),
        );
      },
    );
  }
}

class _MediaTile extends ConsumerWidget {
  const _MediaTile({
    required this.item,
    required this.selecting,
    required this.selected,
  });

  final MediaItem item;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.read(vaultProvider.notifier);
    final durationLabel = item.formattedDuration;

    return GestureDetector(
      onTap: () {
        if (selecting) {
          n.toggleItem(item.id);
        } else if (item.isVideo) {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => VideoViewerScreen(item: item),
          ));
        } else {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => PhotoViewerScreen(item: item),
          ));
        }
      },
      onLongPress: () =>
          selecting ? n.toggleItem(item.id) : n.startSelection(item.id),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: selected
                  ? Border.all(color: AppColors.emerald, width: 2.5)
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: item.isVideo
                  ? const ColoredBox(
                      color: AppColors.surface,
                      child: Center(
                        child: Icon(Icons.play_circle_fill_rounded,
                            color: AppColors.emerald, size: 36),
                      ),
                    )
                  : _EncryptedThumbImage(item: item),
            ),
          ),
          if (item.isFavorite)
            const Positioned(
              left: 5,
              top: 5,
              child: Icon(Icons.favorite_rounded,
                  size: 15, color: AppColors.recordRed),
            ),
          if (item.isVideo)
            Positioned(
              right: 5,
              bottom: 5,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  durationLabel ?? 'MP4',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (selecting)
            Positioned(
              right: 5,
              top: 5,
              child: Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? AppColors.emerald : Colors.white70,
              ),
            ),
        ],
      ),
    );
  }
}

class _EncryptedThumbImage extends ConsumerWidget {
  const _EncryptedThumbImage({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(vaultRepositoryProvider);
    return FutureBuilder<Uint8List?>(
      future: repo.loadThumbnailBytes(item),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes != null) {
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          );
        }
        return const ColoredBox(
          color: AppColors.surface,
          child: Center(
            child: Icon(Icons.photo_rounded,
                color: AppColors.emerald, size: 28),
          ),
        );
      },
    );
  }
}

class _SelectionBar extends ConsumerWidget {
  const _SelectionBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(vaultProvider);
    final selectedItems = [
      for (final m in state.items)
        if (state.selectedIds.contains(m.id)) m,
    ];
    final count = selectedItems.length;
    final n = ref.read(vaultProvider.notifier);

    Future<void> runAction(Future<String> Function() fn) async {
      final msg = await fn();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 24,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _BarAction(
            icon: Icons.ios_share_rounded,
            label: 'Paylaş',
            onTap: count == 0 || state.isWorking
                ? null
                : () => runAction(() => n.shareItems(selectedItems)),
          ),
          _BarAction(
            icon: Icons.file_download_outlined,
            label: 'Dışa Aktar',
            onTap: count == 0 || state.isWorking
                ? null
                : () => runAction(() => n.exportItems(selectedItems)),
          ),
          _BarAction(
            icon: Icons.delete_outline_rounded,
            label: 'Sil',
            color: AppColors.recordRed,
            onTap: count == 0 || state.isWorking ? null : n.deleteSelected,
          ),
        ],
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = AppColors.textPrimary,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = onTap == null ? color.withValues(alpha: 0.35) : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: c),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: c, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
