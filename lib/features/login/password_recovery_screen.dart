import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/tactile/tactile.dart';

class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({super.key});

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await context
        .read<AppController>()
        .sendPasswordReset(_emailController.text);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();

    return Scaffold(
      appBar: AppBar(title: const Text('Reset Password')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Password Recovery',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Enter your account email address and Firebase Authentication will send a password reset link.',
                  style: TextStyle(color: AppColors.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: AppColors.onWell),
                  cursorColor: AppColors.accent,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                  validator: (val) {
                    if (val == null || !val.contains('@')) {
                      return 'Enter a valid email address.';
                    }
                    return null;
                  },
                ),
                if (controller.errorMessage != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    controller.errorMessage!,
                    style: const TextStyle(color: AppColors.dangerInk),
                  ),
                ],
                if (controller.infoMessage != null) ...[
                  const SizedBox(height: 14),
                  TactilePanel(
                    borderColor: AppColors.accentInk,
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      controller.infoMessage!,
                      style: const TextStyle(color: AppColors.accentInk),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                TactileKey(
                  isPrimary: true,
                  onPressed: controller.isBusy ? null : _submit,
                  child: const Center(child: Text('Send Reset Email')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
