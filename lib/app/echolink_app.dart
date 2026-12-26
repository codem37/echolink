import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme/app_theme.dart';
import '../features/calls/incoming_call_overlay.dart';
import '../features/calls/video_call_screen.dart';
import '../features/calls/voice_call_screen.dart';
import '../features/login/welcome_screen.dart';
import '../features/pairing/pairing_invitation_screen.dart';
import '../features/workspace/voice_workspace_screen.dart';
import '../models/pairing_models.dart';
import '../models/session_models.dart';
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
        builder: (context, child) {
          final appCtrl = context.watch<AppController>();
          final showCallOverlay = appCtrl.user != null &&
              appCtrl.isPaired &&
              appCtrl.callState.isActive &&
              !appCtrl.isCallMinimized;
          if (!showCallOverlay) {
            return child ?? const SizedBox.shrink();
          }
          final Widget overlay = appCtrl.callState == EchoCallState.incoming
              ? const IncomingCallOverlay()
              : (appCtrl.activeCallType == EchoCallType.video
                  ? const VideoCallScreen()
                  : const VoiceCallScreen());
          return Stack(
            children: [
              if (child != null) child,
              Positioned.fill(child: overlay),
            ],
          );
        },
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

    return VoiceWorkspaceScreen(
      initialMode: controller.currentRole == PairRole.transmitter
          ? VoiceWorkspaceMode.speak
          : VoiceWorkspaceMode.listen,
    );
  }
}
