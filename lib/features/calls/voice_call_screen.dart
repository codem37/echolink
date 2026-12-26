import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';

/// Full-screen Voice Call UI with mutually exclusive audio routing,
/// independent mic mute and speaker mute, live duration, and minimize control.
class VoiceCallScreen extends StatelessWidget {
  const VoiceCallScreen({super.key});

  String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hh = d.inHours;
    return hh > 0 ? '$hh:$mm:$ss' : '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    final partnerName = (pair != null && user != null)
        ? pair.partnerNameForUid(user.uid)
        : 'Partner';
    final initial = partnerName.isNotEmpty ? partnerName[0].toUpperCase() : 'P';
    final route = controller.audioOutputRoute;
    final micMuted = controller.isMyMicMuted;
    final speakerMuted = controller.isLocalMuted;
    final btAvailable = controller.diagnostics.bluetoothRouteActive;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Minimize Call',
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
          onPressed: controller.minimizeCall,
        ),
        title: const Text('Voice Call'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: StatusPill(
              label: controller.callState.label.toUpperCase(),
              color: controller.callState == EchoCallState.connected
                  ? AppColors.accent
                  : AppColors.accent,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 48).clamp(0.0, double.infinity),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        if (controller.errorMessage != null) ...[
                          Card(
                            color: AppColors.danger.withValues(alpha: 0.14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(color: AppColors.danger),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 8),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    size: 18,
                                    color: AppColors.danger,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      controller.errorMessage!,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.danger,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Dismiss error',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: AppColors.danger,
                                    ),
                                    onPressed: controller.clearMessages,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        const SizedBox(height: 12),
                        CircleAvatar(
                          radius: 52,
                          backgroundColor:
                              AppColors.accent.withValues(alpha: 0.16),
                          child: Text(
                            initial,
                            style: const TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w800,
                              color: AppColors.accent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          partnerName,
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TactileWell(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          child: Text(
                            controller.callState == EchoCallState.connected
                                ? _formatDuration(controller.callDuration)
                                : controller.callState.label,
                            style: AppColors.monoStyle(
                              fontSize: 16,
                              color: controller.callState ==
                                      EchoCallState.connected
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            StatusPill(
                              label: micMuted ? 'MIC MUTED' : 'MIC LIVE',
                              color: micMuted
                                  ? AppColors.danger
                                  : AppColors.accent,
                              icon: micMuted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                            ),
                            StatusPill(
                              label: speakerMuted
                                  ? 'SPEAKER MUTED'
                                  : route.name.toUpperCase(),
                              color: speakerMuted
                                  ? AppColors.accent
                                  : AppColors.textSecondary,
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        AudioWaveformVisualizer(
                          active:
                              controller.callState == EchoCallState.connected &&
                                  !micMuted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Column(
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              children: [
                                const Text(
                                  'Audio Output',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SegmentedButton<AudioOutputRoute>(
                                  segments: [
                                    const ButtonSegment<AudioOutputRoute>(
                                      value: AudioOutputRoute.earpiece,
                                      icon: Icon(
                                        Icons.phone_in_talk_rounded,
                                        size: 16,
                                      ),
                                      label: Text('Earpiece'),
                                    ),
                                    const ButtonSegment<AudioOutputRoute>(
                                      value: AudioOutputRoute.loudspeaker,
                                      icon: Icon(
                                        Icons.volume_up_rounded,
                                        size: 16,
                                      ),
                                      label: Text('Speaker'),
                                    ),
                                    if (btAvailable)
                                      const ButtonSegment<AudioOutputRoute>(
                                        value: AudioOutputRoute.bluetooth,
                                        icon: Icon(
                                          Icons.bluetooth_audio_rounded,
                                          size: 16,
                                        ),
                                        label: Text('BT'),
                                      ),
                                  ],
                                  selected: {
                                    (!btAvailable &&
                                            route == AudioOutputRoute.bluetooth)
                                        ? AudioOutputRoute.earpiece
                                        : route,
                                  },
                                  onSelectionChanged: (sel) {
                                    controller.setAudioOutputRoute(sel.first);
                                  },
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: controller.toggleMyMicMute,
                                        icon: Icon(
                                          micMuted
                                              ? Icons.mic_off_rounded
                                              : Icons.mic_rounded,
                                          color: micMuted
                                              ? AppColors.danger
                                              : null,
                                        ),
                                        label: Text(
                                          micMuted ? 'Unmute Mic' : 'Mute Mic',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: controller.toggleLocalMute,
                                        icon: Icon(
                                          speakerMuted
                                              ? Icons.volume_off_rounded
                                              : Icons.hearing_rounded,
                                          color: speakerMuted
                                              ? AppColors.accent
                                              : null,
                                        ),
                                        label: Text(
                                          speakerMuted
                                              ? 'Unmute Speaker'
                                              : 'Mute Speaker',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (controller.callState == EchoCallState.held) ...[
                          FilledButton.icon(
                            onPressed: controller.resumeHeldCall,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Resume Call'),
                          ),
                          const SizedBox(height: 12),
                        ],
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.danger,
                            foregroundColor: AppColors.background,
                          ),
                          onPressed: controller.endActiveCall,
                          icon: const Icon(Icons.call_end_rounded),
                          label: const Text('End Call'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
