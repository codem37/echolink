import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/microphone_consent_card.dart';
import '../../widgets/turn_usage_card.dart';
import '../calls/active_call_banner.dart';
import '../settings/connection_status_screen.dart';
import '../settings/privacy_permissions_screen.dart';
import 'listen_mode_panel.dart';
import 'shared_map_view.dart';
import 'speak_mode_panel.dart';

enum VoiceWorkspaceMode {
  speak,
  listen,
}

/// Unified 3-tab workspace (Talk, Map, Settings) with bottom nav / rail.
class VoiceWorkspaceScreen extends StatefulWidget {
  const VoiceWorkspaceScreen({
    super.key,
    this.initialMode = VoiceWorkspaceMode.speak,
    this.initialTabIndex = 0,
  });

  final VoiceWorkspaceMode initialMode;
  final int initialTabIndex;

  @override
  State<VoiceWorkspaceScreen> createState() => _VoiceWorkspaceScreenState();
}

class _VoiceWorkspaceScreenState extends State<VoiceWorkspaceScreen> {
  late int _selectedTab;
  int _toneSentTick = 0;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTabIndex.clamp(0, 2);
  }

  Future<void> _handleSendTone(AppController controller) async {
    await controller.sendPartnerTone();
    if (!mounted) return;
    if (controller.pingStatusMessage == 'Sent') {
      setState(() => _toneSentTick++);
    }
  }

  Future<void> _confirmAndDeleteHistory(AppController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete location history?'),
        content: const Text(
          'This removes all saved coordinates for this pair.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.background,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteLocationHistory();
    }
  }

  Future<void> _confirmAndUnpair(AppController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Unpair devices?'),
        content: const Text(
          'Stops all audio, calls, and location sharing immediately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.background,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Unpair'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.unpair();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    if (pair == null || user == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final isTransmitter = pair.roleForUid(user.uid) == PairRole.transmitter;
    final partnerName = pair.partnerNameForUid(user.uid);
    final pendingReq = controller.pendingMicrophoneRequests.isNotEmpty
        ? controller.pendingMicrophoneRequests.first
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final useRail = constraints.maxWidth >= 720;

        final banners = <Widget>[
          if (!controller.firebaseConfigured) ...[
            const LocalPreviewBanner(),
            const SizedBox(height: 12),
          ],
          if (controller.errorMessage != null) ...[
            Card(
              color: AppColors.danger.withValues(alpha: 0.14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AppColors.danger),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
          if (controller.infoMessage != null) ...[
            Card(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss message',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: controller.clearMessages,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (pendingReq != null) ...[
            Card(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.mic_none_rounded,
                      size: 20,
                      color: AppColors.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$partnerName requests microphone',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => controller.respondToMicRequest(
                        pendingReq,
                        accept: false,
                      ),
                      child: const Text('Decline'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 40),
                      ),
                      onPressed: () => controller.respondToMicRequest(
                        pendingReq,
                        accept: true,
                      ),
                      child: const Text('Accept'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (controller.callState.isActive && controller.isCallMinimized) ...[
            const ActiveCallBanner(),
            const SizedBox(height: 12),
          ],
        ];

        Widget tabBody;
        if (_selectedTab == 0) {
          final partnerMicAllowed =
              controller.partnerMicrophoneConsent?.microphoneConsentEnabled ??
                  false;
          final isConnected =
              controller.diagnostics.phase == WebRtcConnectionPhase.connected;
          tabBody = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isTransmitter)
                SpeakModePanel(toneSentTick: _toneSentTick)
              else
                ListenModePanel(toneSentTick: _toneSentTick),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _TalkActionTile(
                      icon: Icons.call_rounded,
                      label: 'Voice Call',
                      onPressed:
                          controller.isBusy ? null : controller.startVoiceCall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TalkActionTile(
                      icon: Icons.videocam_rounded,
                      label: 'Video Call',
                      onPressed:
                          controller.isBusy ? null : controller.startVideoCall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TalkActionTile(
                      icon: Icons.volume_up_rounded,
                      label: 'Send tone',
                      badgeText: controller.partnerAllowsTones ? null : 'off',
                      onPressed: controller.isBusy
                          ? null
                          : () => _handleSendTone(controller),
                    ),
                  ),
                ],
              ),
              if (controller.pingStatusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.pingStatusMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: controller.pingStatusMessage == 'Sent'
                        ? AppColors.success
                        : AppColors.danger,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (isConnected)
                    _StatusChip(
                      icon: controller.diagnostics.usingTurnRelay
                          ? Icons.alt_route_rounded
                          : Icons.bolt_rounded,
                      label: controller.diagnostics.usingTurnRelay
                          ? 'Relay'
                          : 'Direct',
                      color: AppColors.success,
                    ),
                  _StatusChip(
                    icon: partnerMicAllowed
                        ? Icons.mic_rounded
                        : Icons.mic_off_rounded,
                    label: partnerMicAllowed
                        ? 'Partner mic: On'
                        : 'Partner mic: Off',
                    color: partnerMicAllowed
                        ? AppColors.partner
                        : AppColors.textSecondary,
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => setState(() => _selectedTab = 1),
                    child: _StatusChip(
                      icon: controller.isLocationSharing
                          ? Icons.location_on_rounded
                          : Icons.location_off_rounded,
                      label: controller.isLocationSharing
                          ? 'Location: On'
                          : 'Location: Off',
                      color: controller.isLocationSharing
                          ? AppColors.accent
                          : AppColors.textSecondary,
                    ),
                  ),
                  if (controller.diagnostics.bluetoothRouteActive)
                    const _StatusChip(
                      icon: Icons.bluetooth_audio_rounded,
                      label: 'Bluetooth',
                      color: AppColors.partner,
                    ),
                ],
              ),
            ],
          );
        } else if (_selectedTab == 1) {
          tabBody = const SharedMapView();
        } else {
          tabBody = _SettingsTabContent(
            controller: controller,
            onDeleteHistory: () => _confirmAndDeleteHistory(controller),
            onUnpair: () => _confirmAndUnpair(controller),
          );
        }

        final scrollBody = SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...banners,
                  tabBody,
                ],
              ),
            ),
          ),
        );

        final tabTitles = const ['EchoLink · Talk', 'EchoLink · Map', 'EchoLink · Settings'];

        return Scaffold(
          appBar: AppBar(
            title: Text(tabTitles[_selectedTab]),
          ),
          body: SafeArea(
            child: useRail
                ? Row(
                    children: [
                      NavigationRail(
                        selectedIndex: _selectedTab,
                        onDestinationSelected: (i) =>
                            setState(() => _selectedTab = i),
                        labelType: NavigationRailLabelType.all,
                        destinations: const [
                          NavigationRailDestination(
                            icon: Icon(Icons.mic_none_rounded),
                            selectedIcon: Icon(Icons.mic_rounded),
                            label: Text('Talk'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.map_outlined),
                            selectedIcon: Icon(Icons.map_rounded),
                            label: Text('Map'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.settings_outlined),
                            selectedIcon: Icon(Icons.settings_rounded),
                            label: Text('Settings'),
                          ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: scrollBody),
                    ],
                  )
                : scrollBody,
          ),
          bottomNavigationBar: useRail
              ? null
              : NavigationBar(
                  selectedIndex: _selectedTab,
                  onDestinationSelected: (i) =>
                      setState(() => _selectedTab = i),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.mic_none_rounded),
                      selectedIcon: Icon(Icons.mic_rounded),
                      label: 'Talk',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.map_outlined),
                      selectedIcon: Icon(Icons.map_rounded),
                      label: 'Map',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: 'Settings',
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _SettingsTabContent extends StatelessWidget {
  const _SettingsTabContent({
    required this.controller,
    required this.onDeleteHistory,
    required this.onUnpair,
  });

  final AppController controller;
  final VoidCallback onDeleteHistory;
  final VoidCallback onUnpair;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Allow partner tones',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              value: controller.allowPartnerTones,
              activeTrackColor: AppColors.accent,
              onChanged: controller.setAllowPartnerTones,
            ),
          ),
        ),
        const SizedBox(height: 12),
        const MicrophoneConsentCard(),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.security_rounded, color: AppColors.accent),
                title: const Text('Permissions'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PrivacyPermissionsScreen(),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.network_check_rounded, color: AppColors.accent),
                title: const Text('Connection Diagnostics'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ConnectionStatusScreen(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TurnUsageCard(
          status: controller.turnQuotaStatus,
          endpointConfigured: controller.isTurnEndpointConfigured,
          onRefresh: controller.refreshTurnStatus,
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.danger,
            side: const BorderSide(color: AppColors.danger),
          ),
          onPressed: controller.isBusy ? null : onDeleteHistory,
          icon: const Icon(Icons.delete_outline_rounded),
          label: const Text('Delete Location History'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.danger,
            side: const BorderSide(color: AppColors.danger),
          ),
          onPressed: controller.isBusy ? null : onUnpair,
          icon: const Icon(Icons.link_off_rounded),
          label: const Text('Unpair'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: controller.isBusy ? null : controller.signOut,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sign Out'),
        ),
      ],
    );
  }
}

class _TalkActionTile extends StatelessWidget {
  const _TalkActionTile({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.badgeText,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: AppColors.textPrimary),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              if (badgeText != null)
                Positioned(
                  top: -4,
                  right: 0,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      badgeText!,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
