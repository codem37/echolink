import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme/app_theme.dart';
import '../features/listener/listener_dashboard_screen.dart';
import '../features/login/welcome_screen.dart';
import '../features/pairing/pairing_invitation_screen.dart';
import '../features/transmitter/transmitter_dashboard_screen.dart';
import '../models/pairing_models.dart';
import 'app_controller.dart';

class EchoLinkApp extends StatelessWidget {
  const EchoLinkApp({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppController>.value(
      value: controller,
      child: MaterialApp(
        title: 'EchoLink',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        home: const _AuthAndPairingGate(),
      ),
    );
  }
}

class _AuthAndPairingGate extends StatelessWidget {
  const _AuthAndPairingGate();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();

    if (controller.user == null) {
      return const WelcomeScreen();
    }

    if (!controller.isPaired) {
      return const PairingInvitationScreen();
    }

    return controller.currentRole == PairRole.transmitter
        ? const TransmitterDashboardScreen()
        : const ListenerDashboardScreen();
  }
}
