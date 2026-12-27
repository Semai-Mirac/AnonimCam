import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/glass_widgets.dart';
import '../../vault/presentation/vault_lock_controller.dart';
import '../../vault/presentation/vault_providers.dart';
import 'camera_pipeline.dart';
import 'camera_providers.dart';
import 'video_recording_controller.dart';
import 'widgets/camera_bottom_panel.dart';
import 'widgets/camera_extras.dart';
import 'widgets/camera_top_bar.dart';
import 'widgets/live_camera_view.dart';

class CameraScreen extends ConsumerStatefulWidget {
  const CameraScreen({super.key});

  @override
  ConsumerState<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends ConsumerState<CameraScreen>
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
    final pipeline = ref.read(cameraPipelineProvider.notifier);
    final status = ref.read(cameraPipelineProvider).status;
    final rec = ref.read(videoRecordingProvider);

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      // Gelen arama veya arka plana geçişte aktif kaydı güvenle kapat ve şifrele.
      if (rec.isRecording) {
        ref.read(videoRecordingProvider.notifier).handleAppBackgrounded();
      }
      if (state == AppLifecycleState.paused) {
        ref.read(vaultLockProvider.notifier).lock();
        ref.read(vaultRepositoryProvider).clearMemoryCache();
        pipeline.suspend();
      }
    } else if (state == AppLifecycleState.resumed &&
        !ref.read(videoRecordingProvider).isRecording &&
        (status == PipelineStatus.paused ||
            status == PipelineStatus.permissionDenied)) {
      pipeline.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    final recording = ref.watch(cameraUiProvider.select((s) => s.isRecording));
    final message = ref.watch(cameraUiProvider.select((s) => s.hudMessage));
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const LiveCameraView(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                children: [
                  const CameraTopBar(),
                  const DetectionHud(),
                  if (recording)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: EmeraldPillBadge(
                        label: 'KAYIT • AES-256',
                        icon: Icons.fiber_manual_record,
                        color: AppColors.recordRed,
                      ),
                    ),
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: EmeraldPillBadge(
                        label: message,
                        icon: Icons.shield_rounded,
                      ),
                    ),
                  const Spacer(),
                  const CameraBottomPanel(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
