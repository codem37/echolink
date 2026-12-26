import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../calls/active_call_banner.dart';
import '../calls/incoming_call_overlay.dart';
import '../calls/video_call_screen.dart';
import '../calls/voice_call_screen.dart';
import '../settings/account_settings_screen.dart';
import '../settings/connection_status_screen.dart';
import '../settings/privacy_permissions_screen.dart';
import 'listen_mode_panel.dart';
import 'share_location_sheet.dart';
import 'shared_map_view.dart';
import 'speak_mode_panel.dart';

enum VoiceWorkspaceMode {
  speak,
  listen,
}

/// Unified Speak / Listen / Map workspace shell shared by both paired users.
/// Preserves [VoiceWorkspaceMode] when switching to and from Map View.
class VoiceWorkspaceScreen extends StatefulWidget {
  const VoiceWorkspaceScreen({
    super.key,
    required this.initialMode,
  });

  final VoiceWorkspaceMode initialMode;

  @override
  State<VoiceWorkspaceScreen> createState() => _VoiceWorkspaceScreenState();
}

class _VoiceWorkspaceScreenState extends State<VoiceWorkspaceScreen> {
  late VoiceWorkspaceMode _activeMode;
  bool _showMap = false;

  @override
  void initState() {
    super.initState();
    _activeMode = widget.initialMode;
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair!;
    final user = controller.user!;
    final role = pair.roleForUid(user.uid);
    final partnerName = pair.partnerNameForUid(user.uid);
    final phase = controller.diagnostics.phase;
    final peerConnected = phase == WebRtcConnectionPhase.connected;
    final sessionActive = controller.isSharing || controller.isListening;

    if (controller.callState == EchoCallState.incoming) {
      return const IncomingCallOverlay();
    }
    if (controller.callState.isActive && !controller.isCallMinimized) {
      return controller.activeCallType == EchoCallType.video
          ? const VideoCallScreen()
          : const VoiceCallScreen();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 1080;
        final isTablet = constraints.maxWidth >= 720 && !isDesktop;

        final headerStatusRow = Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(
              label: role == PairRole.transmitter
                  ? 'PERSON A · TRANSMITTER'
                  : 'PERSON B · LISTENER',
              color: AppColors.accent,
              icon: role == PairRole.transmitter
                  ? Icons.mic_rounded
                  : Icons.headphones_rounded,
            ),
            StatusPill(
              label: sessionActive
                  ? phase.label.toUpperCase()
                  : 'PAIRED · $partnerName',
              color: peerConnected
                  ? AppColors.accent
                  : (sessionActive
                      ? AppColors.warning
                      : AppColors.textSecondary),
            ),
          ],
        );

        final modeBar = Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment<String>(
                        value: 'speak',
                        icon: Icon(Icons.mic_rounded, size: 17),
                        label: Text('Speak'),
                      ),
                      ButtonSegment<String>(
                        value: 'listen',
                        icon: Icon(Icons.headphones_rounded, size: 17),
                        label: Text('Listen'),
                      ),
                      ButtonSegment<String>(
                        value: 'map',
                        icon: Icon(Icons.map_outlined, size: 17),
                        label: Text('Map'),
                      ),
                    ],
                    selected: {
                      _showMap
                          ? 'map'
                          : (_activeMode == VoiceWorkspaceMode.speak
                              ? 'speak'
                              : 'listen'),
                    },
                    onSelectionChanged: (selection) {
                      final next = selection.first;
                      setState(() {
                        if (next == 'map') {
                          _showMap = true;
                        } else if (next == 'speak') {
                          _showMap = false;
                          _activeMode = VoiceWorkspaceMode.speak;
                        } else {
                          _showMap = false;
                          _activeMode = VoiceWorkspaceMode.listen;
                        }
                      });
                    },
                  ),
                ),
              ],
            ),
          ),
        );

        final activeVoicePanel = _activeMode == VoiceWorkspaceMode.speak
            ? SpeakModePanel(
                onOpenMap: () => setState(() => _showMap = true),
                onSwitchToListen: () => setState(() {
                  _showMap = false;
                  _activeMode = VoiceWorkspaceMode.listen;
                }),
              )
            : ListenModePanel(
                onOpenMap: () => setState(() => _showMap = true),
                onSwitchToSpeak: () => setState(() {
                  _showMap = false;
                  _activeMode = VoiceWorkspaceMode.speak;
                }),
              );

        final mainBody = SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: isDesktop ? 1160 : 680,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!controller.firebaseConfigured) ...[
                      const LocalPreviewBanner(),
                      const SizedBox(height: 14),
                    ],
                    if (controller.infoMessage != null) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: AppColors.accent,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  controller.infoMessage!,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Dismiss message',
                                icon: const Icon(Icons.close_rounded, size: 16),
                                onPressed: controller.clearMessages,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    headerStatusRow,
                    const SizedBox(height: 12),
                    const ActiveCallBanner(),
                    if (controller.callState.isActive &&
                        controller.isCallMinimized)
                      const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: controller.isBusy
                                  ? null
                                  : controller.startVoiceCall,
                              icon: const Icon(Icons.call_rounded, size: 17),
                              label: const Text('Voice Call'),
                            ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: controller.isBusy
                                  ? null
                                  : controller.startVideoCall,
                              icon: const Icon(Icons.videocam_rounded, size: 17),
                              label: const Text('Video Call'),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: () {
                                showModalBottomSheet<void>(
                                  context: context,
                                  backgroundColor: AppColors.surface,
                                  builder: (_) => ShareLocationSheet(
                                    onOpenMap: () =>
                                        setState(() => _showMap = true),
                                  ),
                                );
                              },
                              icon: Icon(
                                controller.isLocationSharing
                                    ? Icons.location_on_rounded
                                    : Icons.share_location_rounded,
                                size: 17,
                              ),
                              label: Text(
                                controller.isLocationSharing
                                    ? 'Sharing Location'
                                    : 'Share Location',
                              ),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: () => setState(() => _showMap = true),
                              icon: const Icon(Icons.map_outlined, size: 17),
                              label: const Text('View on Map'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (!isDesktop && !isTablet) ...[
                      modeBar,
                      const SizedBox(height: 16),
                    ],
                    if (isDesktop && !_showMap)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: activeVoicePanel),
                          const SizedBox(width: 18),
                          Expanded(
                            flex: 5,
                            child: SharedMapView(
                              onBackToVoice: null,
                            ),
                          ),
                        ],
                      )
                    else if (_showMap)
                      SharedMapView(
                        onBackToVoice: () => setState(() => _showMap = false),
                      )
                    else ...[
                      activeVoicePanel,
                      const SizedBox(height: 14),
                      _PartnerToneCard(controller: controller),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );

        return Scaffold(
          appBar: AppBar(
            title: Text(
              _showMap
                  ? 'EchoLink · Map View'
                  : (_activeMode == VoiceWorkspaceMode.speak
                      ? 'EchoLink · Speak'
                      : 'EchoLink · Listen'),
            ),
            actions: [
              IconButton(
                tooltip: _showMap ? 'Return to Voice' : 'Map View',
                icon: Icon(
                  _showMap ? Icons.graphic_eq_rounded : Icons.map_outlined,
                ),
                onPressed: () => setState(() => _showMap = !_showMap),
              ),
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
          body: (isTablet || isDesktop)
              ? Row(
                  children: [
                    NavigationRail(
                      backgroundColor: AppColors.surface,
                      selectedIndex: _showMap
                          ? 2
                          : (_activeMode == VoiceWorkspaceMode.speak ? 0 : 1),
                      onDestinationSelected: (idx) {
                        setState(() {
                          if (idx == 0) {
                            _showMap = false;
                            _activeMode = VoiceWorkspaceMode.speak;
                          } else if (idx == 1) {
                            _showMap = false;
                            _activeMode = VoiceWorkspaceMode.listen;
                          } else {
                            _showMap = true;
                          }
                        });
                      },
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.mic_none_rounded),
                          selectedIcon: Icon(Icons.mic_rounded),
                          label: Text('Speak'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.headphones_outlined),
                          selectedIcon: Icon(Icons.headphones_rounded),
                          label: Text('Listen'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.map_outlined),
                          selectedIcon: Icon(Icons.map_rounded),
                          label: Text('Map'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: mainBody),
                  ],
                )
              : mainBody,
        );
      },
    );
  }
}

class _PartnerToneCard extends StatelessWidget {
  const _PartnerToneCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.notifications_active_outlined,
                  size: 18,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Partner Tone Alert',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                  ),
                  onPressed:
                      controller.isBusy ? null : controller.sendPartnerTone,
                  icon: const Icon(Icons.volume_up_rounded, size: 17),
                  label: const Text('Send tone'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                'Allow partner tones',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              value: controller.allowPartnerTones,
              onChanged: controller.setAllowPartnerTones,
            ),
            if (controller.pingStatusMessage != null) ...[
              const SizedBox(height: 4),
              Text(
                controller.pingStatusMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color: controller.pingStatusMessage == 'Sent'
                      ? AppColors.accent
                      : AppColors.danger,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
