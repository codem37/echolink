import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../models/session_models.dart';
import '../../widgets/link_stage.dart';

/// Talk-tab panel for Person A (Transmitter).
class SpeakModePanel extends StatelessWidget {
  const SpeakModePanel({super.key, this.toneSentTick = 0});

  final int toneSentTick;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final partnerName = pair.partnerNameForUid(user.uid);
    final sharing = controller.isSharing;
    final phase = controller.diagnostics.phase;

    final statusLine = sharing
        ? (phase == WebRtcConnectionPhase.interrupted
            ? 'Audio Interrupted'
            : (phase == WebRtcConnectionPhase.connected
                ? 'Sharing to $partnerName'
                : '${phase.label}...'))
        : 'Ready to share';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinkStage(
          myName: user.displayName,
          partnerName: partnerName,
          isTransmitterRole: true,
          isSharing: sharing,
          isListening: controller.isListening,
          isTwoWayMicActive: controller.isTwoWayMicActive,
          isMuted: controller.isMyMicMuted,
          partnerSharing: false,
          phase: phase,
          statusLine: statusLine,
          toneSentTick: toneSentTick,
        ),
        const SizedBox(height: 12),
        TalkPrimaryControls(
          isLive: sharing,
          isEnabled: !controller.isBusy && !controller.callState.isActive,
          mainIcon: sharing ? Icons.stop_rounded : Icons.mic_rounded,
          mainLabel: sharing ? 'Stop Sharing' : 'Start Sharing',
          onMainPressed: () {
            if (sharing) {
              controller.stopSharing();
            } else {
              controller.startSharing();
            }
          },
          isMuted: controller.isMyMicMuted,
          onMutePressed: sharing ? controller.toggleMyMicMute : null,
          speakerOn: controller.speakerphoneOn,
          onSpeakerPressed: controller.toggleSpeakerphone,
        ),
      ],
    );
  }
}
