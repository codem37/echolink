import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../models/session_models.dart';
import '../../widgets/link_stage.dart';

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
    final phase = controller.diagnostics.phase;

    final statusLine = listening
        ? (phase == WebRtcConnectionPhase.interrupted
            ? 'Audio Interrupted'
            : (phase == WebRtcConnectionPhase.connected
                ? 'Listening to $partnerName'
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
          isTwoWayMicActive: controller.isTwoWayMicActive,
          isMuted: controller.isLocalMuted,
          partnerSharing: partnerSharing,
          phase: phase,
          statusLine: statusLine,
          errorLine: controller.errorMessage,
          toneSentTick: toneSentTick,
        ),
        const SizedBox(height: 12),
        TalkPrimaryControls(
          isLive: listening,
          isEnabled: !controller.isBusy && (listening || partnerSharing),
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
          onMutePressed: controller.toggleLocalMute,
          speakerOn: controller.speakerphoneOn,
          onSpeakerPressed: controller.toggleSpeakerphone,
        ),
      ],
    );
  }
}
