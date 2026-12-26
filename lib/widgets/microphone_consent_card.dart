import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app/app_controller.dart';
import '../core/theme/app_theme.dart';
import '../models/session_models.dart';
import 'tactile/tactile.dart';

/// Displays bilateral standing microphone consent, partner availability,
/// and incoming partner session requests.
class MicrophoneConsentCard extends StatelessWidget {
  const MicrophoneConsentCard({super.key});

  String _formatTime(DateTime? dt) {
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    if (pair == null || user == null) return const SizedBox.shrink();

    final partnerName = pair.partnerNameForUid(user.uid);
    final myConsent = controller.myMicrophoneConsent;
    final partnerConsent = controller.partnerMicrophoneConsent;
    final myEnabled = myConsent?.microphoneConsentEnabled ?? false;
    final partnerEnabled = partnerConsent?.microphoneConsentEnabled ?? false;

    return TactilePanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.verified_user_outlined,
                color: AppColors.accent,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Standing Microphone Consent',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TactileLed(
                label: myEnabled ? 'ENABLED' : 'REVOKED',
                active: myEnabled,
                color: AppColors.accent,
              ),
            ],
          ),
          const SizedBox(height: 10),
          TactileSwitchTile(
            title: 'Allow Partner Voice Requests',
            subtitle: 'Revoking stops your microphone immediately.',
            value: myEnabled,
            onChanged: controller.isBusy
                ? null
                : (val) => controller.setStandingMicrophoneConsent(val),
          ),
          const SizedBox(height: 10),
          TactileWell(
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                Text(
                  'OS Mic: ${controller.permissions.microphoneGranted ? "Granted" : "Not Granted"}',
                  style: AppColors.monoStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Service: ${myConsent?.microphoneServiceActive == true ? "Active" : "Idle"}',
                  style: AppColors.monoStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Capturing: ${controller.isMicCapturing ? "Live" : "Off"}',
                  style: AppColors.monoStyle(
                    fontSize: 11.5,
                    color: controller.isMicCapturing
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                ),
                Text(
                  'WebRTC: ${controller.diagnostics.phase.label}',
                  style: AppColors.monoStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Last Active: ${_formatTime(myConsent?.microphoneLastActiveAt)}',
                  style: AppColors.monoStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 22),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$partnerName Availability',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      partnerEnabled
                          ? 'Standing consent enabled'
                          : 'Standing consent disabled',
                      style: TextStyle(
                        fontSize: 12,
                        color: partnerEnabled
                            ? AppColors.partner
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              TactileKey(
                minHeight: 44,
                onPressed: (!partnerEnabled || controller.isBusy)
                    ? null
                    : controller.requestPartnerVoiceSession,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.call_made_rounded, size: 16),
                    SizedBox(width: 6),
                    Text('Request Session'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
