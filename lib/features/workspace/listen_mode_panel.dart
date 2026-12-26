import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';

/// Concise Talk-tab listener panel for Person B (Listener).
class ListenModePanel extends StatelessWidget {
  const ListenModePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final partnerName = pair.partnerNameForUid(user.uid);
    final partnerSharing = controller.activeSession?.isActive ?? false;
    final listening = controller.isListening;
    final muted = controller.isLocalMuted;
    final phase = controller.diagnostics.phase;
    final peerConnected = phase == WebRtcConnectionPhase.connected;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  listening
                      ? (muted
                          ? Icons.volume_off_rounded
                          : Icons.headphones_rounded)
                      : Icons.hearing_disabled_rounded,
                  color: listening ? AppColors.accent : AppColors.textPrimary,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    listening
                        ? (peerConnected ? 'Listening Live' : '${phase.label}...')
                        : (partnerSharing
                            ? '$partnerName is Sharing'
                            : 'Waiting for $partnerName'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: listening ? 'LIVE' : 'IDLE',
                  color: listening ? AppColors.accent : AppColors.border,
                ),
              ],
            ),
            const SizedBox(height: 16),
            AudioWaveformVisualizer(
              active: listening && peerConnected && !muted,
            ),
            if (controller.errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                controller.errorMessage!,
                style: const TextStyle(color: AppColors.danger, fontSize: 13),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor:
                    listening ? AppColors.danger : AppColors.accent,
                foregroundColor: AppColors.background,
              ),
              onPressed: controller.isBusy || (!listening && !partnerSharing)
                  ? null
                  : () {
                      if (listening) {
                        controller.stopListening();
                      } else {
                        controller.startListening();
                      }
                    },
              icon: Icon(
                listening ? Icons.stop_rounded : Icons.headphones_rounded,
              ),
              label: Text(listening ? 'Stop Listening' : 'Listen Live'),
            ),
            if (listening) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: controller.toggleLocalMute,
                      icon: Icon(
                        muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      ),
                      label: Text(muted ? 'Unmute' : 'Mute'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: controller.toggleSpeakerphone,
                      icon: const Icon(Icons.speaker_phone_rounded),
                      label: Text(
                        controller.speakerphoneOn ? 'Speaker' : 'Earpiece',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
