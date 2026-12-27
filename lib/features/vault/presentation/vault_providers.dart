import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/security/storage_guard.dart';
import '../../../core/security/vault_crypto_service.dart';
import '../data/vault_repository.dart';
import '../domain/vault_models.dart';
import 'vault_lock_controller.dart';

final vaultRepositoryProvider = Provider<VaultRepository>((ref) {
  return VaultRepository(keyService: ref.watch(vaultKeyServiceProvider));
});

class VaultState {
  const VaultState({
    required this.items,
    this.isLoading = false,
    this.isWorking = false,
    this.filter = VaultFilter.all,
    this.selecting = false,
    this.selectedIds = const <int>{},
    this.searching = false,
    this.query = '',
  });

  final List<MediaItem> items;
  final bool isLoading;
  final bool isWorking;
  final VaultFilter filter;
  final bool selecting;
  final Set<int> selectedIds;
  final bool searching;
  final String query;

  List<MediaItem> get visibleItems {
    final q = query.trim().toLowerCase();
    return items.where((m) {
      final okFilter = switch (filter) {
        VaultFilter.all => true,
        VaultFilter.videos => m.isVideo,
        VaultFilter.photos => !m.isVideo,
        VaultFilter.favorites => m.isFavorite,
      };
      return okFilter &&
          (q.isEmpty ||
              m.title.toLowerCase().contains(q) ||
              m.exportFileName.toLowerCase().contains(q));
    }).toList();
  }

  VaultState copyWith({
    List<MediaItem>? items,
    bool? isLoading,
    bool? isWorking,
    VaultFilter? filter,
    bool? selecting,
    Set<int>? selectedIds,
    bool? searching,
    String? query,
  }) {
    return VaultState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isWorking: isWorking ?? this.isWorking,
      filter: filter ?? this.filter,
      selecting: selecting ?? this.selecting,
      selectedIds: selectedIds ?? this.selectedIds,
      searching: searching ?? this.searching,
      query: query ?? this.query,
    );
  }
}

class VaultNotifier extends Notifier<VaultState> {
  VaultRepository get _repo => ref.read(vaultRepositoryProvider);

  @override
  VaultState build() {
    Future.microtask(_bootstrap);
    return const VaultState(items: [], isLoading: true);
  }

  Future<void> _bootstrap() async {
    await _repo.cleanupOrphanStagingFiles();
    await refresh();
  }

  /// Şifreli kasadaki öğeleri yeniden okur.
  Future<void> refresh() async {
    try {
      final items = await _repo.loadItems();
      state = state.copyWith(items: items, isLoading: false);
    } catch (e) {
      debugPrint('Şifreli kasa okunamadı: $e');
      state = state.copyWith(isLoading: false);
    }
  }

  void setFilter(VaultFilter f) => state = state.copyWith(filter: f);

  void toggleSelectionMode() {
    state = state.copyWith(
      selecting: !state.selecting,
      selectedIds: const <int>{},
    );
  }

  void startSelection(int id) {
    state = state.copyWith(selecting: true, selectedIds: {id});
  }

  void toggleItem(int id) {
    final next = {...state.selectedIds};
    if (!next.add(id)) next.remove(id);
    state = state.copyWith(selectedIds: next);
  }

  Future<void> toggleFavorite(int id) async {
    var nextVal = false;
    state = state.copyWith(items: [
      for (final m in state.items)
        if (m.id == id)
          () {
            nextVal = !m.isFavorite;
            return m.copyWith(isFavorite: nextVal);
          }()
        else
          m,
    ]);
    await _repo.updateFavorite(id, nextVal);
  }

  Future<void> deleteSelected() async {
    final ids = {...state.selectedIds};
    if (ids.isEmpty) return;
    state = state.copyWith(
      items: state.items.where((m) => !ids.contains(m.id)).toList(),
      selecting: false,
      selectedIds: const <int>{},
    );
    await _repo.deleteItems(ids);
  }

  Future<void> deleteSingle(int id) async {
    state = state.copyWith(
      items: state.items.where((m) => m.id != id).toList(),
      selectedIds: {...state.selectedIds}..remove(id),
    );
    await _repo.deleteItems({id});
  }

  /// Seçili öğelerin yalnızca metadata'sı temizlenmiş ve efekti piksellere gömülü
  /// kopyalarını sistem paylaşım penceresiyle paylaşır ve ardından geçici dosyaları siler.
  Future<String> shareItems(List<MediaItem> targets) async {
    if (targets.isEmpty || state.isWorking) return 'Öğe seçilmedi';
    state = state.copyWith(isWorking: true);
    final tempFiles = <File>[];
    try {
      for (final item in targets) {
        tempFiles.add(await _repo.materializeCleanTempCopy(item));
      }
      await SharePlus.instance.share(
        ShareParams(
          files: [
            for (final f in tempFiles) XFile(f.path),
          ],
        ),
      );
      state = state.copyWith(
        isWorking: false,
        selecting: false,
        selectedIds: const <int>{},
      );
      return '${tempFiles.length} temizlenmiş öğe paylaşıldı';
    } catch (e) {
      state = state.copyWith(isWorking: false);
      return 'Paylaşım başarısız oldu';
    } finally {
      for (final f in tempFiles) {
        await VaultCryptoService.secureDelete(f.path);
      }
    }
  }

  /// Seçili öğelerin yalnızca metadata'sı temizlenmiş kopyalarını dışa aktarır
  /// (Android: `Download/AnonimCam`, iOS: `Dosyalar/AnonimCam/Exports`) ve geçici dosyaları siler.
  Future<String> exportItems(List<MediaItem> targets) async {
    if (targets.isEmpty || state.isWorking) return 'Öğe seçilmedi';
    state = state.copyWith(isWorking: true);
    final tempFiles = <File>[];
    var lastDestination = '';
    try {
      for (final item in targets) {
        final clean = await _repo.materializeCleanTempCopy(item);
        tempFiles.add(clean);
        lastDestination = await SystemIoBridge.exportCleanFile(
          sourcePath: clean.path,
          fileName: item.exportFileName,
          mimeType: item.mimeType,
        );
      }
      state = state.copyWith(
        isWorking: false,
        selecting: false,
        selectedIds: const <int>{},
      );
      if (targets.length == 1) {
        return 'Dışa aktarıldı: $lastDestination';
      }
      return '${targets.length} öğe dışa aktarıldı (Download/AnonimCam)';
    } catch (e) {
      state = state.copyWith(isWorking: false);
      return 'Dışa aktarma başarısız: $e';
    } finally {
      for (final f in tempFiles) {
        await VaultCryptoService.secureDelete(f.path);
      }
    }
  }

  void toggleSearch() {
    state = state.copyWith(searching: !state.searching, query: '');
  }

  void setQuery(String q) => state = state.copyWith(query: q);
}

final vaultProvider =
    NotifierProvider<VaultNotifier, VaultState>(VaultNotifier.new);
