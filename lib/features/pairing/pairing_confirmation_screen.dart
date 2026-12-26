import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../widgets/echolink_widgets.dart';

class PairingConfirmationScreen extends StatelessWidget {
  const PairingConfirmationScreen({
    super.key,
    required this.invite,
  });

  final PairInvite invite;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final yourRole = invite.creatorRole == PairRole.transmitter
        ? 'Person B (Listener)'
        : 'Person A (Microphone Transmitter)';

    return Scaffold(
      appBar: AppBar(title: const Text('Confirm Pairing')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const StatusPill(
                        label: 'ONE-TIME INVITATION',
                        color: AppColors.accent,
                        icon: Icons.verified_outlined,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Pair with ${invite.creatorName}',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        invite.creatorEmail,
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const Divider(height: 28),
                      _InfoLine(label: 'Invitation Code', value: invite.inviteCode),
                      const SizedBox(height: 10),
                      _InfoLine(label: 'Your Assigned Role', value: yourRole),
                      const SizedBox(height: 10),
                      const _InfoLine(
                        label: 'Connection Limit',
                        value: 'Strictly 2 authorized accounts',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Text(
                  'By confirming, only you and this partner can access signaling for this pair. Either person can unpair at any time to revoke access immediately.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ),
              const Spacer(),
              if (controller.errorMessage != null) ...[
                Text(
                  controller.errorMessage!,
                  style: const TextStyle(color: AppColors.danger),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
              ],
              FilledButton(
                onPressed: controller.isBusy
                    ? null
                    : () async {
                        final ok =
                            await controller.acceptInvite(invite.inviteCode);
                        if (ok && context.mounted) {
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        }
                      },
                child: controller.isBusy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: AppColors.background,
                        ),
                      )
                    : const Text('Confirm & Pair'),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
      ],
    );
  }
}
