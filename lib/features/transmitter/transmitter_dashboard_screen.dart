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

/// Screen 6: Person A Microphone Dashboard.
class TransmitterDashboardScreen extends StatelessWidget {
  const TransmitterDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final partnerName = pair.partnerNameForUid(controller.user!.uid);
    final sharing = controller.isSharing;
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
                    label: 'PERSON A · TRANSMITTER',
                    color: AppColors.accent,
                    icon: Icons.mic_rounded,
                  ),
                  StatusPill(
                    label: sharing
                        ? phase.label.toUpperCase()
                        : 'PAIRED · $partnerName',
                    color: peerConnected
                        ? AppColors.accent
                        : (sharing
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
                          color: sharing
                              ? AppColors.accent.withValues(alpha: 0.16)
                              : AppColors.surfaceElevated,
                          border: Border.all(
                            color: sharing
                                ? AppColors.accent
                                : AppColors.border,
                            width: 2.5,
                          ),
                        ),
                        child: Icon(
                          sharing ? Icons.mic_rounded : Icons.mic_off_rounded,
                          size: 54,
                          color: sharing
                              ? AppColors.accent
                              : AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        sharing
                            ? (phase == WebRtcConnectionPhase.interrupted
                                ? 'Audio Interrupted'
                                : 'Microphone Active')
                            : 'Microphone Stopped',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        sharing
                            ? (phase == WebRtcConnectionPhase.interrupted
                                ? 'Microphone is paused during a system call, Siri, or alarm.'
                                : 'Live audio is streaming to $partnerName. Only you can stop sharing.')
                            : 'Only you can start microphone sharing. $partnerName cannot activate your microphone remotely.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      AudioWaveformVisualizer(
                        active: sharing &&
                            phase != WebRtcConnectionPhase.interrupted,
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
                              sharing ? AppColors.danger : AppColors.accent,
                          foregroundColor:
                              sharing ? Colors.white : const Color(0xFF04170B),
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
                        icon: Icon(
                          sharing ? Icons.stop_rounded : Icons.mic_rounded,
                        ),
                        label: Text(
                          sharing ? 'Stop Sharing Immediately' : 'Start Sharing',
                        ),
                      ),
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
                  title: const Text('Connection & Audio Route'),
                  subtitle: Text(
                    'ICE: ${controller.diagnostics.iceState} · Bluetooth: ${controller.diagnostics.bluetoothRouteActive ? "Active" : "Standard"}',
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
