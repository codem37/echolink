import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';

/// Full-screen Incoming Voice / Video Call overlay with Accept & Reject.
class IncomingCallOverlay extends StatelessWidget {
  const IncomingCallOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final call = controller.activeCall;
    final pair = controller.activePair;
    final user = controller.user;
    final partnerName = (pair != null && user != null)
        ? pair.partnerNameForUid(user.uid)
        : 'Partner';
    final isVideo = call?.callType == EchoCallType.video;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              if (controller.errorMessage != null) ...[
                ErrorBanner(controller.errorMessage!, controller.clearMessages),
              ],
              const Spacer(),
              Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.surfaceElevated,
                  border: Border.all(color: AppColors.accent, width: 2.5),
                ),
                child: Icon(
                  isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                  size: 48,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                isVideo ? 'Incoming Video Call' : 'Incoming Voice Call',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentInk,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                partnerName,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Encrypted peer-to-peer EchoLink call',
                style: TextStyle(color: AppColors.textSecondary),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: TactileKey(
                      isPrimary: true,
                      backgroundColor: AppColors.danger,
                      foregroundColor: Colors.white,
                      borderColor: AppColors.danger,
                      onPressed: controller.rejectIncomingCall,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.call_end_rounded),
                          SizedBox(width: 8),
                          Text('Reject'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: TactileKey(
                      isPrimary: true,
                      onPressed: controller.isBusy
                          ? null
                          : controller.acceptIncomingCall,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            isVideo
                                ? Icons.videocam_rounded
                                : Icons.call_rounded,
                          ),
                          const SizedBox(width: 8),
                          const Text('Accept'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
