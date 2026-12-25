import 'package:flutter/foundation.dart';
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
                  const SizedBox(width: 8),
                  Flexible(
                    child: StatusPill(
                      label: sharing
                          ? phase.label.toUpperCase()
                          : 'PAIRED · $partnerName',
                      color: peerConnected
                          ? AppColors.accent
                          : (sharing
                              ? AppColors.warning
                              : AppColors.textSecondary),
                    ),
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
                        const SizedBox(height: 10),
                        if (controller.lastLocationRecord != null) ...[
                          Text(
                            'Last fix: ${controller.lastLocationRecord!.latitude.toStringAsFixed(5)}, '
                            '${controller.lastLocationRecord!.longitude.toStringAsFixed(5)} '
                            '(±${controller.lastLocationRecord!.accuracy.toStringAsFixed(0)}m) · '
                            '${_formatLocalTime(controller.lastLocationRecord!.recordedAt)}',
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ] else ...[
                          const Text(
                            'Adaptive 5–10s GPS updates with offline SQLite queue & 30-day D1 retention.',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                        Text(
                          controller.lastLocationUploadedAt != null
                              ? 'Last upload: ${_formatLocalTime(controller.lastLocationUploadedAt!)}'
                              : 'Last upload: Not yet uploaded',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        if (controller.locationError != null &&
                            controller.locationError!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            controller.locationError!,
                            style: const TextStyle(
                              color: AppColors.warning,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          defaultTargetPlatform == TargetPlatform.android
                              ? 'For background & Recents survival, allow location "All the time" and set battery to Unrestricted.'
                              : 'Allow "Always" location access for locked-screen sharing. Force-quitting the app stops sharing.',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                        if (controller.locationPermissionStatus != null &&
                            !controller.locationPermissionStatus!.backgroundGranted) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: controller.openLocationAppSettings,
                                icon: const Icon(Icons.location_searching, size: 16),
                                label: const Text('Location Settings'),
                              ),
                              if (defaultTargetPlatform == TargetPlatform.android)
                                TextButton.icon(
                                  onPressed:
                                      controller.openBatteryOptimizationSettings,
                                  icon: const Icon(Icons.battery_saver, size: 16),
                                  label: const Text('Battery Settings'),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 50),
                                  backgroundColor: controller.isLocationSharing
                                      ? AppColors.danger
                                      : AppColors.accent,
                                  foregroundColor: controller.isLocationSharing
                                      ? Colors.white
                                      : AppColors.background,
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
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 1,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 50),
                                ),
                                onPressed: controller.isBusy
                                    ? null
                                    : controller.deleteLocationHistory,
                                icon: const Icon(Icons.delete_outline, size: 18),
                                label: const Text(
                                  'Delete',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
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

  static String _formatLocalTime(DateTime utc) {
    final local = utc.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
}
