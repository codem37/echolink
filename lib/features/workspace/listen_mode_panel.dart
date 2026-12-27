import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/link_stage.dart';
import '../../widgets/tactile/tactile.dart';

/// Talk-tab panel for Person B (Listener).
class ListenModePanel extends StatelessWidget {
  const ListenModePanel({super.key, this.toneSentTick = 0});

  final int toneSentTick;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final partnerName = pair.partnerNameForUid(user.uid);
    final partnerSharing = controller.activeSession?.isActive ?? false;
    final listening = controller.isListening;
    final talkingBack = controller.isTwoWayMicActive;
    final phase = controller.diagnostics.phase;

    final statusLine = listening
        ? (phase == WebRtcConnectionPhase.interrupted
            ? 'Audio Interrupted'
            : (phase == WebRtcConnectionPhase.connected
                ? (talkingBack
                    ? 'Two-way with $partnerName'
                    : 'Listening to $partnerName')
                : '${phase.label}...'))
        : (partnerSharing
            ? '$partnerName is Sharing'
            : 'Waiting for $partnerName');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinkStage(
          myName: user.displayName,
          partnerName: partnerName,
          isTransmitterRole: false,
          isSharing: controller.isSharing,
          isListening: listening,
          isTwoWayMicActive: talkingBack,
          isMuted: controller.isLocalMuted,
          partnerSharing: partnerSharing,
          phase: phase,
          statusLine: statusLine,
          toneSentTick: toneSentTick,
        ),
        const SizedBox(height: 12),
        TalkPrimaryControls(
          isLive: listening,
          isEnabled: !controller.isBusy &&
              !controller.callState.isActive &&
              (listening || partnerSharing),
          mainIcon: listening ? Icons.stop_rounded : Icons.headphones_rounded,
          mainLabel: listening ? 'Stop Listening' : 'Listen Live',
          onMainPressed: () {
            if (listening) {
              controller.stopListening();
            } else {
              controller.startListening();
            }
          },
          isMuted: controller.isLocalMuted,
          onMutePressed: listening ? controller.toggleLocalMute : null,
          muteIcon: Icons.volume_off_rounded,
          unmuteIcon: Icons.volume_up_rounded,
          muteTooltip: 'Mute playback',
          unmuteTooltip: 'Unmute playback',
          speakerOn: controller.speakerphoneOn,
          onSpeakerPressed: controller.toggleSpeakerphone,
        ),
        if (listening) ...[
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              TactileKey(
                isPrimary: !talkingBack,
                backgroundColor:
                    talkingBack ? AppColors.danger : AppColors.surfaceElevated,
                foregroundColor:
                    talkingBack ? Colors.white : AppColors.accent,
                borderColor: talkingBack ? AppColors.danger : AppColors.border,
                onPressed: controller.isBusy
                    ? null
                    : () {
                        if (talkingBack) {
                          controller.disableTwoWayMic();
                        } else {
                          controller.enableTwoWayMic();
                        }
                      },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      talkingBack ? Icons.mic_off_rounded : Icons.mic_rounded,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(talkingBack ? 'Stop Talking' : 'Talk Back'),
                  ],
                ),
              ),
              if (talkingBack)
                TactileKey(
                  foregroundColor: controller.isMyMicMuted
                      ? AppColors.dangerInk
                      : AppColors.textPrimary,
                  borderColor: controller.isMyMicMuted
                      ? AppColors.dangerInk
                      : AppColors.border,
                  onPressed: controller.toggleMyMicMute,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        controller.isMyMicMuted
                            ? Icons.mic_off_rounded
                            : Icons.mic_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(controller.isMyMicMuted ? 'Unmute Mic' : 'Mute Mic'),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
