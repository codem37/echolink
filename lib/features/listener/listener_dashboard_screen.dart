import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/turn_usage_card.dart';
import '../settings/account_settings_screen.dart';
import '../settings/connection_status_screen.dart';
import '../settings/privacy_permissions_screen.dart';

/// Screen 7: Person B Listening Dashboard.
class ListenerDashboardScreen extends StatelessWidget {
  const ListenerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final partnerName = pair.partnerNameForUid(controller.user!.uid);
    final session = controller.activeSession;
    final partnerSharing = session != null && session.isActive;
    final listening = controller.isListening;
    final muted = controller.isLocalMuted;
    final speakerOn = controller.speakerphoneOn;
    final phase = controller.diagnostics.phase;
    final peerConnected = phase == WebRtcConnectionPhase.connected;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.graphic_eq_rounded, color: AppColors.accent),
            SizedBox(width: 8),
            Text('EchoLink'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Connection Status',
            icon: const Icon(Icons.network_check_rounded),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ConnectionStatusScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Privacy & Permissions',
            icon: const Icon(Icons.shield_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PrivacyPermissionsScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Account Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AccountSettingsScreen(),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!controller.firebaseConfigured) ...[
                const LocalPreviewBanner(),
                const SizedBox(height: 14),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const StatusPill(
                    label: 'PERSON B · LISTENER',
                    color: AppColors.accent,
                    icon: Icons.headphones_rounded,
                  ),
                  StatusPill(
                    label: listening
                        ? phase.label.toUpperCase()
                        : (partnerSharing
                            ? '$partnerName SHARING'
                            : '$partnerName IDLE'),
                    color: peerConnected
                        ? AppColors.accent
                        : (listening || partnerSharing
                            ? AppColors.warning
                            : AppColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: listening
                              ? AppColors.accent.withValues(alpha: 0.16)
                              : AppColors.surfaceElevated,
                          border: Border.all(
                            color: listening
                                ? AppColors.accent
                                : AppColors.border,
                            width: 2.5,
                          ),
                        ),
                        child: Icon(
                          listening
                              ? (muted
                                  ? Icons.volume_off_rounded
                                  : Icons.headphones_rounded)
                              : Icons.hearing_disabled_rounded,
                          size: 54,
                          color: listening
                              ? AppColors.accent
                              : AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        listening
                            ? (muted
                                ? 'Local Audio Muted'
                                : (peerConnected
                                    ? 'Listening Live'
                                    : '${phase.label}...'))
                            : (partnerSharing
                                ? '$partnerName is Sharing'
                                : 'Waiting for $partnerName'),
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        partnerSharing
                            ? (peerConnected
                                ? 'Receiving encrypted real-time audio.'
                                : 'Tap Listen Live to establish encrypted real-time audio.')
                            : 'You can listen only after $partnerName explicitly taps Start Sharing.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      AudioWaveformVisualizer(
                        active: listening && peerConnected && !muted,
                      ),
                      const SizedBox(height: 26),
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
                      if (listening) ...[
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
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TurnUsageCard(
                status: controller.turnQuotaStatus,
                endpointConfigured: controller.isTurnEndpointConfigured,
                onRefresh: controller.refreshTurnStatus,
              ),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.network_check_rounded,
                    color: AppColors.accent,
                  ),
                  title: const Text('Connection Status'),
                  subtitle: Text(
                    'ICE: ${controller.diagnostics.iceState} · Peer: ${controller.diagnostics.peerState}',
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ConnectionStatusScreen(),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
