import 'dart:io';

import 'package:anonimcam/core/security/vault_key_service.dart';
import 'package:anonimcam/features/camera/presentation/camera_pipeline.dart';
import 'package:anonimcam/features/vault/data/vault_repository.dart';
import 'package:anonimcam/features/vault/presentation/vault_lock_controller.dart';
import 'package:anonimcam/features/vault/presentation/vault_providers.dart';
import 'package:anonimcam/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Gerçek kamera olmadan UI testi: hattı başlatmaz, "izin yok" ekranını gösterir.
class _FakePipeline extends CameraPipelineNotifier {
  @override
  PipelineState build() {
    super.build();
    return const PipelineState(PipelineStatus.permissionDenied);
  }

  @override
  Future<void> start() async {}
}

class _TestKeyService extends VaultKeyService {
  final Uint8List _key = Uint8List(32);
  String? _pin;

  @override
  Future<Uint8List> getOrCreateMasterKey() async => _key;

  @override
  Future<bool> hasFallbackPin() async => _pin != null;

  @override
  Future<void> setFallbackPin(String pin) async => _pin = pin;

  @override
  Future<bool> verifyFallbackPin(String pin) async => _pin == pin;
}

Future<void> _pump(WidgetTester tester, Size size, Directory tempDir) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final keyService = _TestKeyService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        cameraPipelineProvider.overrideWith(_FakePipeline.new),
        vaultKeyServiceProvider.overrideWithValue(keyService),
        vaultRepositoryProvider.overrideWithValue(
          VaultRepository(keyService: keyService, overrideRootDir: tempDir),
        ),
      ],
      child: const AnonimCamApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('anonimcam_widget_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  for (final size in [const Size(320, 568), const Size(412, 915)]) {
    testWidgets('Vizör taşma olmadan açılır $size', (tester) async {
      await _pump(tester, size, tempDir);
      expect(find.text('1080p • 30fps'), findsOneWidget);
      expect(find.text('Bulanık'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'Gizli Galeri kilitliyken kilit kapısı açılır; kilit kapatılınca galeri ve seçim çubuğu çalışır',
      (tester) async {
    await _pump(tester, const Size(360, 740), tempDir);

    // 1. Kilit aktifken Gizli Galeri'ye girildiğinde kilit ekranı görünmeli
    await tester.tap(find.text('Gizli Galeri'));
    await tester.pumpAndSettle();
    expect(find.text('AES-256 Şifreli Kasa'), findsOneWidget);
    expect(find.text('EXIF Temizlendi'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();

    // 2. Ayarlardan kaliteyi değiştir ve kasa kilidini kapat
    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p • 30fps'));
    await tester.pumpAndSettle();
    final lockRow = find.ancestor(
      of: find.text('Şifreli Galeri Kilidi (PIN / Biyometrik)'),
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(of: lockRow, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();
    expect(find.text('720p • 30fps'), findsOneWidget);

    // 3. Artık Gizli Galeri doğrudan açılmalı ve seçim çubuğu çalışmalı
    await tester.tap(find.text('Gizli Galeri'));
    await tester.pumpAndSettle();
    expect(find.text('EXIF Temizlendi'), findsOneWidget);
    await tester.tap(find.text('Seç'));
    await tester.pumpAndSettle();
    expect(find.text('Paylaş'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
