import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/microphone_consent_card.dart';
import '../../widgets/turn_usage_card.dart';
import '../settings/connection_status_screen.dart';
import '../settings/privacy_permissions_screen.dart';

/// Unified Listen mode panel shared across mobile, tablet, and desktop layouts.
class ListenModePanel extends StatelessWidget {
  const ListenModePanel({
    super.key,
    required this.onOpenMap,
    required this.onSwitchToSpeak,
  });

  final VoidCallback onOpenMap;
  final VoidCallback onSwitchToSpeak;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final isListenerRole = pair.roleForUid(user.uid) == PairRole.listener;
    final partnerName = pair.partnerNameForUid(user.uid);
    final partnerSharing = controller.activeSession?.isActive ?? false;
    final listening = controller.isListening;
    final sharing = controller.isSharing;
    final muted = controller.isLocalMuted;
    final speakerOn = controller.speakerphoneOn;
    final phase = controller.diagnostics.phase;
    final peerConnected = phase == WebRtcConnectionPhase.connected;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 112,
                  height: 112,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (listening || sharing)
                        ? AppColors.accent.withValues(alpha: 0.16)
                        : AppColors.surfaceElevated,
                    border: Border.all(
                      color: (listening || sharing)
                          ? AppColors.accent
                          : AppColors.border,
                      width: 2.5,
                    ),
                  ),
                  child: Icon(
                    (listening || sharing)
                        ? (muted
                            ? Icons.volume_off_rounded
                            : Icons.headphones_rounded)
                        : Icons.hearing_disabled_rounded,
                    size: 50,
                    color: (listening || sharing)
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  listening
                      ? (muted
                          ? 'Local Audio Muted'
                          : (peerConnected
                              ? 'Listening Live'
                              : '${phase.label}...'))
                      : (sharing
                          ? (muted ? 'Partner Audio Muted' : 'Receiving Two-Way')
                          : (partnerSharing
                              ? '$partnerName is Sharing'
                              : 'Waiting for $partnerName')),
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  isListenerRole
                      ? (partnerSharing
                          ? (peerConnected
                              ? 'Receiving encrypted real-time audio.'
                              : 'Tap Listen Live to establish encrypted real-time audio.')
                          : 'You can listen only after $partnerName explicitly taps Start Sharing.')
                      : (sharing
                          ? 'Control partner playback, speaker routing, and two-way audio.'
                          : 'Start sharing in Speak mode to establish a live audio session.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                AudioWaveformVisualizer(
                  active: (listening || sharing) && peerConnected && !muted,
                ),
                const SizedBox(height: 22),
                if (controller.errorMessage != null) ...[
                  Text(
                    controller.errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (isListenerRole) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          listening ? AppColors.danger : AppColors.accent,
                      foregroundColor:
                          listening ? Colors.white : const Color(0xFF04170B),
                    ),
                    onPressed: controller.isBusy ||
                            (!listening && !partnerSharing)
                        ? null
                        : () {
                            if (listening) {
                              controller.stopListening();
                            } else {
                              controller.startListening();
                            }
                          },
                    icon: Icon(
                      listening
                          ? Icons.call_end_rounded
                          : Icons.headphones_rounded,
                    ),
                    label: Text(listening ? 'Disconnect' : 'Listen Live'),
                  ),
                ] else ...[
                  FilledButton.icon(
                    onPressed: onSwitchToSpeak,
                    icon: const Icon(Icons.mic_rounded),
                    label: Text(
                      sharing
                          ? 'Manage Outgoing Mic in Speak'
                          : 'Open Speak Mode',
                    ),
                  ),
                ],
                if (listening || sharing) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: controller.toggleLocalMute,
                    icon: Icon(
                      muted
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                    ),
                    label: Text(
                      muted ? 'Unmute Local Playback' : 'Mute Local Playback',
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: controller.toggleSpeakerphone,
                    icon: Icon(
                      speakerOn
                          ? Icons.speaker_phone_rounded
                          : Icons.phone_in_talk_rounded,
                    ),
                    label: Text(
                      speakerOn
                          ? 'Output: Loudspeaker (Tap for Earpiece)'
                          : 'Output: Earpiece (Tap for Speaker)',
                    ),
                  ),
                ],
                if (isListenerRole && listening) ...[
                  const SizedBox(height: 10),
                  if (!controller.isTwoWayMicActive)
                    OutlinedButton.icon(
                      onPressed: controller.isBusy
                          ? null
                          : controller.enableTwoWayMic,
                      icon: const Icon(Icons.mic_rounded),
                      label: const Text('Enable Two-Way Mic'),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: controller.toggleMyMicMute,
                            icon: Icon(
                              controller.isMyMicMuted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                            ),
                            label: Text(
                              controller.isMyMicMuted
                                  ? 'Unmute My Mic'
                                  : 'Mute My Mic',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: controller.disableTwoWayMic,
                            icon: const Icon(Icons.stop_rounded),
                            label: const Text('Stop My Mic'),
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const MicrophoneConsentCard(),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.map_outlined, color: AppColors.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$partnerName Live Map',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        controller.remoteCurrentLocation == null
                            ? 'Open Map View to inspect live coordinates & D1 history.'
                            : 'Latest: ${controller.remoteCurrentLocation!.latitude.toStringAsFixed(4)}, '
                                '${controller.remoteCurrentLocation!.longitude.toStringAsFixed(4)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                  ),
                  onPressed: onOpenMap,
                  child: const Text('Map View'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (controller.isTurnEndpointConfigured) ...[
          TurnUsageCard(
            status: controller.turnQuotaStatus,
            endpointConfigured: controller.isTurnEndpointConfigured,
            onRefresh: controller.refreshTurnStatus,
          ),
          const SizedBox(height: 16),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ConnectionStatusScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.network_check_rounded),
                    label: const Text('Diagnostics'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PrivacyPermissionsScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.shield_outlined),
                    label: const Text('Permissions'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
