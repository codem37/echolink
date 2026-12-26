import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/config/webrtc_config.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';

/// Screen 8: Connection Status & WebRTC Diagnostics.
class ConnectionStatusScreen extends StatelessWidget {
  const ConnectionStatusScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final diag = controller.diagnostics;
    final session = controller.activeSession;

    final Color phaseColor;
    final String phaseBadge;
    switch (diag.phase) {
      case WebRtcConnectionPhase.connected:
        phaseColor = AppColors.accent;
        phaseBadge = 'MEDIA SESSION ACTIVE · CONNECTED';
        break;
      case WebRtcConnectionPhase.connecting:
        phaseColor = AppColors.accent;
        phaseBadge = 'CONNECTING';
        break;
      case WebRtcConnectionPhase.reconnecting:
        phaseColor = AppColors.accent;
        phaseBadge = 'RECONNECTING';
        break;
      case WebRtcConnectionPhase.interrupted:
        phaseColor = AppColors.accent;
        phaseBadge = 'AUDIO INTERRUPTED';
        break;
      case WebRtcConnectionPhase.failed:
        phaseColor = AppColors.danger;
        phaseBadge = 'CONNECTION FAILED';
        break;
      case WebRtcConnectionPhase.disconnected:
        phaseColor = AppColors.textSecondary;
        phaseBadge = 'DISCONNECTED';
        break;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Connection Status')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TactilePanel(
              padding: const EdgeInsets.all(20),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StatusPill(
                      label: phaseBadge,
                      color: phaseColor,
                      icon: Icons.sensors_rounded,
                    ),
                    const SizedBox(height: 18),
                    _DiagRow(
                      label: 'Firebase Backend',
                      value: controller.firebaseConfigured
                          ? 'Connected'
                          : 'Not configured (Local Preview)',
                    ),
                    _DiagRow(
                      label: 'Pairing State',
                      value: controller.isPaired ? 'Active (2 members)' : 'Unpaired',
                    ),
                    _DiagRow(
                      label: 'Signaling Session',
                      value: session?.status.name ?? 'none',
                    ),
                    _DiagRow(
                      label: 'WebRTC Phase',
                      value: diag.phase.label,
                    ),
                    _DiagRow(label: 'WebRTC Peer', value: diag.peerState),
                    _DiagRow(label: 'ICE State', value: diag.iceState),
                    _DiagRow(label: 'Signaling', value: diag.signalingState),
                    _DiagRow(
                      label: 'Media Transport',
                      value: 'DTLS-SRTP Encrypted',
                    ),
                    _DiagRow(
                      label: 'TURN Endpoint',
                      value: controller.isTurnEndpointConfigured
                          ? 'Configured (${diag.turnServersCount} TURN)'
                          : 'Not configured (STUN only)',
                    ),
                    if (controller.isTurnEndpointConfigured) ...[
                      _DiagRow(
                        label: 'TURN Transports',
                        value:
                            'UDP:${controller.turnFetchDiagnostics.hasUdp ? "Y" : "N"} · '
                            'TCP:${controller.turnFetchDiagnostics.hasTcp ? "Y" : "N"} · '
                            'TLS:${controller.turnFetchDiagnostics.hasTls ? "Y" : "N"} · '
                            'Creds:${controller.turnFetchDiagnostics.hasCredentials ? "Y" : "N"}',
                      ),
                      if (controller.turnFetchDiagnostics.httpStatus != null)
                        _DiagRow(
                          label: 'TURN HTTP Status',
                          value:
                              'HTTP ${controller.turnFetchDiagnostics.httpStatus}',
                        ),
                      if (controller.turnFetchDiagnostics.errorSummary != null)
                        _DiagRow(
                          label: 'TURN Fetch Error',
                          value: controller.turnFetchDiagnostics.errorSummary!,
                        ),
                    ],
                    _DiagRow(
                      label: 'ICE Policy',
                      value: controller.forceRelayMode
                          ? 'relay (Diagnostic)'
                          : 'all (P2P + TURN fallback)',
                    ),
                    _DiagRow(
                      label: 'Network Path',
                      value: diag.phase == WebRtcConnectionPhase.connected
                          ? (diag.usingTurnRelay
                              ? 'TURN Relay'
                              : 'Direct P2P')
                          : 'Pending',
                    ),
                    _DiagRow(
                      label: 'Bluetooth Audio',
                      value: diag.bluetoothRouteActive ? 'Active' : 'Inactive',
                    ),
                    _DiagRow(
                      label: 'Background Service',
                      value: diag.backgroundServiceActive ? 'Running' : 'Stopped',
                      showDivider: false,
                    ),
                  ],
                ),
            ),
            const SizedBox(height: 14),
            Card(
              child: SwitchListTile(
                title: const Text(
                  'Relay-Only Diagnostic Mode (TURN)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  controller.forceRelayMode
                      ? 'iceTransportPolicy: relay — forces all media through Cloudflare TURN.'
                      : 'iceTransportPolicy: all — tries direct P2P first and falls back to TURN.',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
                value: controller.forceRelayMode,
                onChanged: controller.isSharing || controller.isListening
                    ? null
                    : controller.setForceRelayMode,
              ),
            ),
            if (diag.lastError != null) ...[
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    diag.lastError!,
                    style: const TextStyle(color: AppColors.accent),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'NAT / TURN Relay Notice',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      WebRtcConfig.hasTurnEndpoint
                          ? 'Cloudflare TURN credential endpoint is configured. EchoLink tries direct peer-to-peer STUN first and falls back to TURN (UDP/TCP/TLS 443) when networks block P2P.'
                          : 'Direct peer-to-peer WebRTC uses free STUN servers by default, which cannot traverse all mobile carrier NATs. Configure ECHOLINK_TURN_CREDENTIAL_URL to enable Cloudflare TURN fallback.',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({
    required this.label,
    required this.value,
    this.showDivider = true,
  });

  final String label;
  final String value;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              Flexible(
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  style: AppColors.monoStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showDivider) const Divider(height: 1),
      ],
    );
  }
}
