import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app/app_controller.dart';
import '../core/theme/app_theme.dart';
import '../models/session_models.dart';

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
    final pendingRequests = controller.pendingMicrophoneRequests;

    return Card(
      child: Padding(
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
                Text(
                  myEnabled ? 'ENABLED' : 'REVOKED',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: myEnabled ? AppColors.accent : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Allow Partner Voice Requests',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Persists across restarts until you turn it off. Revoking stops your outgoing mic immediately.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              value: myEnabled,
              activeTrackColor: AppColors.accent,
              onChanged: controller.isBusy
                  ? null
                  : (val) => controller.setStandingMicrophoneConsent(val),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  'OS Mic: ${controller.permissions.microphoneGranted ? "Granted" : "Not Granted"}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Service: ${myConsent?.microphoneServiceActive == true ? "Active" : "Idle"}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Capturing: ${controller.isMicCapturing ? "Live" : "Off"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: controller.isMicCapturing
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                ),
                Text(
                  'WebRTC: ${controller.diagnostics.phase.label}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  'Last Active: ${_formatTime(myConsent?.microphoneLastActiveAt)}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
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
                              ? AppColors.accent
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: (!partnerEnabled || controller.isBusy)
                      ? null
                      : controller.requestPartnerVoiceSession,
                  icon: const Icon(Icons.call_made_rounded, size: 16),
                  label: const Text('Request Session'),
                ),
              ],
            ),
            if (pendingRequests.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.accent),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '$partnerName requested a voice session',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () => controller.respondToMicRequest(
                              pendingRequests.first,
                              accept: true,
                            ),
                            child: const Text('Accept'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => controller.respondToMicRequest(
                              pendingRequests.first,
                              accept: false,
                            ),
                            child: const Text('Decline'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
