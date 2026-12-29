import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/microphone_consent_card.dart';
import '../../widgets/tactile/tactile.dart';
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
              foregroundColor: Colors.white,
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
    final isListener = controller.currentRole == PairRole.listener;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Unpair devices?'),
        content: Text(
          isListener
              ? 'Stops all audio, calls, and location sharing immediately. You can also delete saved location history before unpairing.'
              : 'Stops all audio, calls, and location sharing immediately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('Cancel'),
          ),
          if (isListener)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.dangerInk,
                side: const BorderSide(color: AppColors.dangerInk),
              ),
              onPressed: () => Navigator.of(ctx).pop('delete_and_unpair'),
              child: const Text('Delete History & Unpair'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop('unpair'),
            child: const Text('Unpair'),
          ),
        ],
      ),
    );
    if (choice == 'delete_and_unpair') {
      // Keep the pair if deletion fails, so the error stays visible.
      if (await controller.deleteLocationHistory()) {
        await controller.unpair();
      }
    } else if (choice == 'unpair') {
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
            ErrorBanner(controller.errorMessage!, controller.clearMessages),
            const SizedBox(height: 12),
          ],
          if (controller.infoMessage != null) ...[
            TactilePanel(
              elevated: true,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.onWell,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss message',
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: AppColors.onWell,
                    ),
                    onPressed: controller.clearMessages,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (pendingReq != null) ...[
            TactilePanel(
              borderColor: AppColors.accentInk,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.mic_none_rounded,
                    size: 20,
                    color: AppColors.accentInk,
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
                  TactileKey(
                    minHeight: 40,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    onPressed: () => controller.respondToMicRequest(
                      pendingReq,
                      accept: false,
                    ),
                    child: const Text('Decline'),
                  ),
                  const SizedBox(width: 6),
                  TactileKey(
                    isPrimary: true,
                    minHeight: 40,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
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
                      color: AppColors.success,
                      onPressed:
                          controller.isBusy ? null : controller.startVoiceCall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TalkActionTile(
                      icon: Icons.videocam_rounded,
                      label: 'Video Call',
                      color: AppColors.partner,
                      onPressed:
                          controller.isBusy ? null : controller.startVideoCall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TalkActionTile(
                      icon: Icons.volume_up_rounded,
                      label: 'Send tone',
                      color: AppColors.warning,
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
                    fontWeight: FontWeight.w700,
                    color: controller.pingStatusMessage == 'Sent'
                        ? AppColors.accentInk
                        : AppColors.dangerInk,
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

        const tabTitles = ['EchoLink · Talk', 'EchoLink · Map', 'EchoLink · Settings'];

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
        TactilePanel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TactileSwitchTile(
                title: 'Allow partner tones',
                value: controller.allowPartnerTones,
                onChanged: controller.setAllowPartnerTones,
              ),
              if (controller.notificationPermissionDeniedForTones) ...[
                const SizedBox(height: 8),
                Text(
                  'Notifications are turned off. Enable notifications in Settings to receive partner tones when EchoLink is in the background or closed.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.danger,
                      ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: controller.openAppSettings,
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    label: const Text('Open Settings'),
                  ),
                ),
              ],
              if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.android &&
                  controller.allowPartnerTones) ...[
                const SizedBox(height: 6),
                Text(
                  'Swiping EchoLink from Recents still delivers tones, but App Info -> Force Stop blocks alerts until EchoLink is reopened.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: controller.openBatteryOptimizationSettings,
                    icon: const Icon(Icons.battery_saver_outlined, size: 18),
                    label: const Text('Battery Settings'),
                  ),
                ),
              ],
              if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.iOS &&
                  controller.allowPartnerTones) ...[
                const SizedBox(height: 8),
                _IosBarkRelaySection(controller: controller),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        const MicrophoneConsentCard(),
        const SizedBox(height: 12),
        TactilePanel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.security_rounded,
                  color: AppColors.accentInk,
                ),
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
                leading: const Icon(
                  Icons.network_check_rounded,
                  color: AppColors.accentInk,
                ),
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
        if (controller.currentRole == PairRole.listener) ...[
          TactileKey(
            borderColor: AppColors.dangerInk,
            foregroundColor: AppColors.dangerInk,
            onPressed: controller.isBusy ? null : onDeleteHistory,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.delete_outline_rounded),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Delete Location History',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        TactileKey(
          borderColor: AppColors.dangerInk,
          foregroundColor: AppColors.dangerInk,
          onPressed: controller.isBusy ? null : onUnpair,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.link_off_rounded),
              SizedBox(width: 8),
              Flexible(
                child: Text('Unpair', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        TactileKey(
          onPressed: controller.isBusy ? null : controller.signOut,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.logout_rounded),
              SizedBox(width: 8),
              Flexible(
                child: Text('Sign Out', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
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
    required this.color,
  });

  final Color color;

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    return TactileKey(
      minHeight: 68,
      foregroundColor: color,
      borderColor: color.withValues(alpha: 0.55),
      backgroundColor: color.withValues(alpha: 0.14),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      onPressed: onPressed,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
                  color: AppColors.wellBackground,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  badgeText!,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.onWell,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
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
    final active = color != AppColors.textSecondary && color != AppColors.textMuted;
    return TactileLed(
      label: label,
      active: active,
      color: color,
    );
  }
}

class _IosBarkRelaySection extends StatefulWidget {
  const _IosBarkRelaySection({required this.controller});

  final AppController controller;

  @override
  State<_IosBarkRelaySection> createState() => _IosBarkRelaySectionState();
}

class _IosBarkRelaySectionState extends State<_IosBarkRelaySection> {
  late final TextEditingController _keyCtrl;
  late final TextEditingController _soundCtrl;
  bool _timeSensitive = false;
  String? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController(text: widget.controller.barkKey ?? '');
    _soundCtrl = TextEditingController(text: widget.controller.barkSound ?? '');
    _timeSensitive = widget.controller.barkTimeSensitive;
  }

  @override
  void didUpdateWidget(covariant _IosBarkRelaySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_keyCtrl.text.isEmpty && (widget.controller.barkKey ?? '').isNotEmpty) {
      _keyCtrl.text = widget.controller.barkKey!;
    }
    if (_soundCtrl.text.isEmpty &&
        (widget.controller.barkSound ?? '').isNotEmpty) {
      _soundCtrl.text = widget.controller.barkSound!;
    }
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _soundCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final code = c.webPushPairCode;
    final expiresAt = c.webPushCodeExpiresAt;
    final remainingMin = expiresAt == null
        ? null
        : expiresAt.difference(DateTime.now()).inMinutes.clamp(0, 10);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'iOS Background Alerts (Sideloaded Builds)',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 6),
        Text(
          'Option 1 — Safari Web Push (No extra app)',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: AppColors.accentInk,
              ),
        ),
        const SizedBox(height: 4),
        Text(
          c.webPushEnabled
              ? 'Status: Connected (uses standard iPhone alert sound; works with Safari and Home Screen app closed).'
              : 'Status: Not linked (uses standard iPhone alert sound; works with Safari and Home Screen app closed).',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: c.webPushEnabled
                    ? AppColors.success
                    : AppColors.textSecondary,
              ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      final err = await c.generateWebPushPairCode();
                      if (mounted) {
                        setState(() {
                          _busy = false;
                          if (err != null) _status = err;
                        });
                      }
                    },
              child: const Text('Generate pairing code'),
            ),
            TextButton(
              onPressed: _busy ? null : c.refreshWebPushStatus,
              child: const Text('Refresh status'),
            ),
            if (c.webPushEnabled)
              TextButton(
                onPressed: _busy ? null : c.disconnectWebPush,
                child: const Text('Disconnect'),
              ),
          ],
        ),
        if (code != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Code: $code${remainingMin != null ? ' (${remainingMin}m left)' : ''}',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                ),
              ),
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  setState(() => _status = 'Pairing code copied.');
                },
                child: const Text('Copy'),
              ),
              if (c.webPushSetupUrl != null)
                TextButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: c.webPushSetupUrl!));
                    setState(() => _status = 'Setup URL copied—open in Safari.');
                  },
                  child: const Text('Copy Setup URL'),
                ),
            ],
          ),
        ],
        const Divider(height: 20),
        Text(
          'Option 2 — Bark Relay (Custom chime)',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: AppColors.accentInk,
              ),
        ),
        const SizedBox(height: 4),
        Text(
          'Requires free Bark app from the App Store.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _keyCtrl,
          decoration: const InputDecoration(
            labelText: 'Bark device key',
            hintText: 'e.g. aBcDeFgHiJkLmN1234',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _soundCtrl,
          decoration: const InputDecoration(
            labelText: 'Sound name (optional)',
            hintText: 'e.g. minuet',
            isDense: true,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Time-sensitive'),
          value: _timeSensitive,
          onChanged: (v) => setState(() => _timeSensitive = v),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() {
                        _busy = true;
                        _status = null;
                      });
                      final err = await c.saveBarkRelayConfig(
                        barkKey: _keyCtrl.text,
                        sound: _soundCtrl.text,
                        timeSensitive: _timeSensitive,
                      );
                      if (mounted) {
                        setState(() {
                          _busy = false;
                          _status = err ??
                              (_keyCtrl.text.trim().isEmpty
                                  ? 'Bark relay cleared.'
                                  : 'Bark relay saved.');
                        });
                      }
                    },
              child: const Text('Save'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() {
                        _busy = true;
                        _status = null;
                      });
                      final msg = await c.sendBarkTestAlert(
                        barkKey: _keyCtrl.text,
                        sound: _soundCtrl.text,
                        timeSensitive: _timeSensitive,
                      );
                      if (mounted) {
                        setState(() {
                          _busy = false;
                          _status = msg;
                        });
                      }
                    },
              child: const Text('Test alert'),
            ),
          ],
        ),
        if (_status != null) ...[
          const SizedBox(height: 4),
          Text(
            _status!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _status!.startsWith('Test failed') ||
                          _status!.contains('Invalid')
                      ? AppColors.danger
                      : AppColors.accentInk,
                ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Sideloaded iOS builds cannot use native APNs without a paid Apple Developer account.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
        ),
      ],
    );
  }
}
