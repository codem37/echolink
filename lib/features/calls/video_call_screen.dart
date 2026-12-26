import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';

/// Full-screen Video Call UI with remote video main view, movable PiP local
/// camera preview, camera/front-rear toggles, audio output selector, and minimize.
class VideoCallScreen extends StatefulWidget {
  const VideoCallScreen({super.key});

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends State<VideoCallScreen> {
  double _pipRight = 16;
  double _pipTop = 84;

  String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hh = d.inHours;
    return hh > 0 ? '$hh:$mm:$ss' : '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    final partnerName = (pair != null && user != null)
        ? pair.partnerNameForUid(user.uid)
        : 'Partner';
    final micMuted = controller.isMyMicMuted;
    final speakerMuted = controller.isLocalMuted;
    final camOn = controller.isCameraEnabled;
    final route = controller.audioOutputRoute;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: controller.callState == EchoCallState.connected &&
                      controller.webRtcService.remoteRenderer.srcObject != null
                  ? RTCVideoView(
                      controller.webRtcService.remoteRenderer,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    )
                  : Container(
                      color: AppColors.background,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.videocam_rounded,
                              size: 54,
                              color: AppColors.accent,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              partnerName,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              controller.callState.label,
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            // Top bar
            Positioned(
              left: 12,
              right: 12,
              top: 12,
              child: Row(
                children: [
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                    ),
                    tooltip: 'Minimize Video Call',
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    onPressed: controller.minimizeCall,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          partnerName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TactileWell(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          child: Text(
                            controller.callState == EchoCallState.connected
                                ? _formatDuration(controller.callDuration)
                                : controller.callState.label,
                            style: AppColors.monoStyle(
                              fontSize: 12,
                              color: controller.callState ==
                                      EchoCallState.connected
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusPill(
                    label: controller.callState.label.toUpperCase(),
                    color: controller.callState == EchoCallState.connected
                        ? AppColors.accent
                        : AppColors.accent,
                  ),
                ],
              ),
            ),
            // Movable local PiP camera preview
            if (controller.errorMessage != null)
              Positioned(
                left: 12,
                right: 12,
                top: 72,
                child: TactilePanel(
                  borderColor: AppColors.danger,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: AppColors.danger,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          controller.errorMessage!,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.danger,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Dismiss error',
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: AppColors.danger,
                        ),
                        onPressed: controller.clearMessages,
                      ),
                    ],
                  ),
                ),
              ),
            Positioned(
              right: _pipRight,
              top: _pipTop,
              child: GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    _pipRight = (_pipRight - details.delta.dx).clamp(8.0, 220.0);
                    _pipTop = (_pipTop + details.delta.dy).clamp(64.0, 460.0);
                  });
                },
                child: Container(
                  width: 108,
                  height: 152,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.accent, width: 1.5),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: camOn &&
                          controller.webRtcService.localRenderer.srcObject !=
                              null
                      ? RTCVideoView(
                          controller.webRtcService.localRenderer,
                          mirror: controller.isFrontCamera,
                          objectFit:
                              RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        )
                      : const Center(
                          child: Icon(
                            Icons.videocam_off_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ),
                ),
              ),
            ),
            // Bottom control bar
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Card(
                color: AppColors.background.withValues(alpha: 0.92),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.callState == EchoCallState.held) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: FilledButton.icon(
                            onPressed: controller.resumeHeldCall,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Resume Call'),
                          ),
                        ),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          _CallCircleBtn(
                            tooltip: micMuted ? 'Unmute Mic' : 'Mute Mic',
                            icon: micMuted
                                ? Icons.mic_off_rounded
                                : Icons.mic_rounded,
                            active: !micMuted,
                            onPressed: controller.toggleMyMicMute,
                          ),
                          _CallCircleBtn(
                            tooltip: camOn ? 'Camera Off' : 'Camera On',
                            icon: camOn
                                ? Icons.videocam_rounded
                                : Icons.videocam_off_rounded,
                            active: camOn,
                            onPressed: controller.toggleCamera,
                          ),
                          _CallCircleBtn(
                            tooltip: 'Switch Camera',
                            icon: Icons.cameraswitch_rounded,
                            active: true,
                            onPressed: controller.switchCamera,
                          ),
                          _CallCircleBtn(
                            tooltip: route == AudioOutputRoute.loudspeaker
                                ? 'Switch to Earpiece'
                                : 'Switch to Speaker',
                            icon: route == AudioOutputRoute.loudspeaker
                                ? Icons.volume_up_rounded
                                : Icons.phone_in_talk_rounded,
                            active: route == AudioOutputRoute.loudspeaker,
                            onPressed: controller.toggleSpeakerphone,
                          ),
                          _CallCircleBtn(
                            tooltip: speakerMuted
                                ? 'Unmute Speaker'
                                : 'Mute Speaker',
                            icon: speakerMuted
                                ? Icons.volume_off_rounded
                                : Icons.hearing_rounded,
                            active: !speakerMuted,
                            onPressed: controller.toggleLocalMute,
                          ),
                          IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.danger,
                              foregroundColor: AppColors.background,
                              minimumSize: const Size(52, 52),
                            ),
                            tooltip: 'End Call',
                            icon: const Icon(Icons.call_end_rounded),
                            onPressed: controller.endActiveCall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallCircleBtn extends StatelessWidget {
  const _CallCircleBtn({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      style: IconButton.styleFrom(
        backgroundColor:
            active ? AppColors.surfaceElevated : AppColors.danger.withValues(alpha: 0.25),
        foregroundColor: active ? AppColors.textPrimary : AppColors.danger,
        minimumSize: const Size(48, 48),
      ),
      tooltip: tooltip,
      icon: Icon(icon),
      onPressed: onPressed,
    );
  }
}
