import 'package:flutter/foundation.dart';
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

/// Unified Speak mode panel shared across mobile, tablet, and desktop layouts.
class SpeakModePanel extends StatelessWidget {
  const SpeakModePanel({
    super.key,
    required this.onOpenMap,
    required this.onSwitchToListen,
  });

  final VoidCallback onOpenMap;
  final VoidCallback onSwitchToListen;

  String _formatUtcTime(DateTime? dt) {
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final isTransmitterRole = pair.roleForUid(user.uid) == PairRole.transmitter;
    final partnerName = pair.partnerNameForUid(user.uid);
    final sharing = controller.isSharing;
    final twoWayMic = controller.isTwoWayMicActive;
    final micActive = isTransmitterRole ? sharing : twoWayMic;
    final phase = controller.diagnostics.phase;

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
                    color: micActive
                        ? AppColors.accent.withValues(alpha: 0.16)
                        : AppColors.surfaceElevated,
                    border: Border.all(
                      color: micActive ? AppColors.accent : AppColors.border,
                      width: 2.5,
                    ),
                  ),
                  child: Icon(
                    micActive ? Icons.mic_rounded : Icons.mic_off_rounded,
                    size: 50,
                    color: micActive
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  micActive
                      ? (phase == WebRtcConnectionPhase.interrupted
                          ? 'Audio Interrupted'
                          : 'Microphone Active')
                      : 'Microphone Stopped',
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  micActive
                      ? (phase == WebRtcConnectionPhase.interrupted
                          ? 'Microphone is paused during a system call, Siri, or alarm.'
                          : 'Live audio is streaming to $partnerName. Only you can stop your microphone.')
                      : (isTransmitterRole
                          ? 'Only you can start microphone sharing. $partnerName cannot activate your microphone remotely.'
                          : (controller.isListening
                              ? 'Enable your two-way microphone to speak back to $partnerName.'
                              : 'Join Listen mode first to activate two-way microphone speaking.')),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                AudioWaveformVisualizer(
                  active: controller.isMicCapturing,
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
                if (isTransmitterRole)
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
                  )
                else if (controller.isListening)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          twoWayMic ? AppColors.danger : AppColors.accent,
                      foregroundColor:
                          twoWayMic ? Colors.white : const Color(0xFF04170B),
                    ),
                    onPressed: controller.isBusy
                        ? null
                        : () {
                            if (twoWayMic) {
                              controller.disableTwoWayMic();
                            } else {
                              controller.enableTwoWayMic();
                            }
                          },
                    icon: Icon(
                      twoWayMic ? Icons.stop_rounded : Icons.mic_rounded,
                    ),
                    label: Text(
                      twoWayMic ? 'Stop My Mic' : 'Enable Two-Way Mic',
                    ),
                  )
                else
                  FilledButton.icon(
                    onPressed: onSwitchToListen,
                    icon: const Icon(Icons.headphones_rounded),
                    label: const Text('Switch to Listen Mode'),
                  ),
                if (micActive) ...[
                  const SizedBox(height: 10),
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
                            controller.isMyMicMuted ? 'Unmute Mic' : 'Mute Mic',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: controller.toggleLocalMute,
                          icon: Icon(
                            controller.isLocalMuted
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                          ),
                          label: Text(
                            controller.isLocalMuted
                                ? 'Unmute Partner'
                                : 'Mute Partner',
                          ),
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
        if (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      StatusPill(
                        label: controller.isLocationSharing
                            ? 'GPS SHARING · ADAPTIVE'
                            : 'GPS STOPPED',
                        color: controller.isLocationSharing
                            ? AppColors.accent
                            : AppColors.textSecondary,
                        icon: Icons.location_on_outlined,
                      ),
                      Text(
                        'Pending: ${controller.pendingLocationCount}',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    controller.lastLocationRecord == null
                        ? 'No GPS fix captured yet.'
                        : 'Last fix: ${controller.lastLocationRecord!.latitude.toStringAsFixed(5)}, '
                            '${controller.lastLocationRecord!.longitude.toStringAsFixed(5)} '
                            '(±${controller.lastLocationRecord!.accuracy.toStringAsFixed(0)}m)',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Last upload: ${_formatUtcTime(controller.lastLocationUploadedAt)} · '
                    'Captured: ${_formatUtcTime(controller.lastLocationRecord?.recordedAt)}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  if (controller.locationError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      controller.locationError!,
                      style: const TextStyle(
                        color: AppColors.danger,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: controller.isLocationSharing
                                ? AppColors.danger
                                : AppColors.accent,
                            foregroundColor: controller.isLocationSharing
                                ? Colors.white
                                : const Color(0xFF04170B),
                          ),
                          onPressed: controller.isBusy
                              ? null
                              : () {
                                  if (controller.isLocationSharing) {
                                    controller.stopLocationSharing();
                                  } else {
                                    controller.startLocationSharing();
                                  }
                                },
                          icon: Icon(
                            controller.isLocationSharing
                                ? Icons.location_off_rounded
                                : Icons.my_location_rounded,
                          ),
                          label: Text(
                            controller.isLocationSharing
                                ? 'Stop GPS'
                                : 'Share GPS',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: controller.isBusy
                              ? null
                              : controller.deleteLocationHistory,
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('Delete'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: onOpenMap,
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Open Map View'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ] else ...[
          OutlinedButton.icon(
            onPressed: onOpenMap,
            icon: const Icon(Icons.map_outlined),
            label: const Text('Open Map View'),
          ),
          const SizedBox(height: 16),
        ],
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
