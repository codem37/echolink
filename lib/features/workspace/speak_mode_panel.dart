import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';

/// Concise Talk-tab microphone panel for Person A (Transmitter).
class SpeakModePanel extends StatelessWidget {
  const SpeakModePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final partnerName = pair.partnerNameForUid(user.uid);
    final sharing = controller.isSharing;
    final phase = controller.diagnostics.phase;
    final muted = controller.isMyMicMuted;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  sharing ? Icons.mic_rounded : Icons.mic_off_rounded,
                  color: sharing ? AppColors.accent : AppColors.textPrimary,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    sharing
                        ? (phase == WebRtcConnectionPhase.interrupted
                            ? 'Audio Interrupted'
                            : 'Sharing to $partnerName')
                        : 'Microphone Stopped',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: sharing ? 'LIVE' : 'IDLE',
                  color: sharing ? AppColors.accent : AppColors.border,
                ),
              ],
            ),
            const SizedBox(height: 16),
            AudioWaveformVisualizer(active: controller.isMicCapturing),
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
                backgroundColor: sharing ? AppColors.danger : AppColors.accent,
                foregroundColor: AppColors.background,
              ),
              onPressed: controller.isBusy
                  ? null
                  : () {
                      if (sharing) {
                        controller.stopSharing();
                      } else {
                        controller.startSharing();
                      }
                    },
              icon: Icon(sharing ? Icons.stop_rounded : Icons.mic_rounded),
              label: Text(sharing ? 'Stop Sharing' : 'Start Sharing'),
            ),
            if (sharing) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: controller.toggleMyMicMute,
                      icon: Icon(
                        muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      ),
                      label: Text(muted ? 'Unmute' : 'Mute'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: controller.toggleSpeakerphone,
                      icon: const Icon(Icons.volume_up_rounded),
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
