import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';
import '../settings/account_settings_screen.dart';
import '../settings/privacy_permissions_screen.dart';
import 'pairing_confirmation_screen.dart';

class PairingInvitationScreen extends StatefulWidget {
  const PairingInvitationScreen({super.key});

  @override
  State<PairingInvitationScreen> createState() =>
      _PairingInvitationScreenState();
}

class _PairingInvitationScreenState extends State<PairingInvitationScreen> {
  final _codeController = TextEditingController();
  PairRole _myRole = PairRole.transmitter;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _generateInvite() async {
    final controller = context.read<AppController>();
    await controller.createPairingInvite(myRole: _myRole);
  }

  Future<void> _lookupInvite() async {
    final code = _codeController.text.trim().toUpperCase();
    if (code.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the 8-character invitation code.')),
      );
      return;
    }
    final controller = context.read<AppController>();
    final invite = await controller.lookupInvite(code);
    if (invite != null && mounted) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PairingConfirmationScreen(invite: invite),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final invite = controller.pendingInvite;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pair Devices'),
        actions: [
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
              TactilePanel(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'OPTION 1 · INVITE YOUR PARTNER',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Choose your role for this two-person connection:',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Center(
                      child: TactileLatchingKeys<PairRole>(
                        options: const [
                          (
                            value: PairRole.transmitter,
                            label: 'Person A (Mic)',
                            icon: Icons.mic_none_rounded,
                          ),
                          (
                            value: PairRole.listener,
                            label: 'Person B (Listen)',
                            icon: Icons.headphones_rounded,
                          ),
                        ],
                        selected: _myRole,
                        onChanged: (val) => setState(() => _myRole = val),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TactileKey(
                      isPrimary: true,
                      onPressed: controller.isBusy ? null : _generateInvite,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.qr_code_2_rounded),
                          SizedBox(width: 8),
                          Text('Generate One-Time Invite'),
                        ],
                      ),
                    ),
                    if (invite != null) ...[
                      const SizedBox(height: 18),
                      TactileWell(
                        padding: const EdgeInsets.all(16),
                        borderColor: AppColors.accent.withValues(alpha: 0.4),
                        child: Column(
                          children: [
                            const Text(
                              'SHARE THIS ONE-TIME CODE',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              invite.inviteCode,
                              style: AppColors.monoStyle(
                                color: AppColors.accent,
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                              ).copyWith(letterSpacing: 4),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Expires in 15 minutes · Single use only',
                              style: TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TactileKey(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: invite.inviteCode),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Invite code copied.'),
                                  ),
                                );
                              },
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.copy_rounded, size: 18),
                                  SizedBox(width: 8),
                                  Text('Copy Code'),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'OPTION 2 · ENTER INVITATION CODE',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _codeController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: '8-character code from partner',
                          hintText: 'e.g. X7K9M2PQ',
                          prefixIcon: Icon(Icons.link_rounded),
                        ),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: controller.isBusy ? null : _lookupInvite,
                        child: const Text('Review & Confirm Pairing'),
                      ),
                    ],
                  ),
                ),
              ),
              if (controller.errorMessage != null) ...[
                const SizedBox(height: 14),
                Text(
                  controller.errorMessage!,
                  style: const TextStyle(color: AppColors.danger),
                  textAlign: TextAlign.center,
                ),
              ],
              if (!controller.firebaseConfigured) ...[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'LOCAL PREVIEW SHORTCUT',
                          style: TextStyle(
                            color: AppColors.accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Preview the paired Person A or Person B dashboard locally while Firebase is unconfigured.',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () =>
                                    controller.togglePreviewPairing(
                                  asRole: PairRole.transmitter,
                                ),
                                child: const Text('Preview Person A'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () =>
                                    controller.togglePreviewPairing(
                                  asRole: PairRole.listener,
                                ),
                                child: const Text('Preview Person B'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
