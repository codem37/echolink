import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/session_models.dart';
import '../../widgets/tactile/tactile.dart';

/// Persistent banner shown when a call is minimized so the user can navigate
/// across Speak, Listen, and Map views and return to the call at any time.
class ActiveCallBanner extends StatelessWidget {
  const ActiveCallBanner({super.key});

  String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    if (!controller.callState.isActive || !controller.isCallMinimized) {
      return const SizedBox.shrink();
    }
    final isVideo = controller.activeCallType == EchoCallType.video;

    return TactilePanel(
      elevated: true,
      borderColor: AppColors.success,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(
            isVideo ? Icons.videocam_rounded : Icons.call_rounded,
            color: AppColors.success,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isVideo ? 'Video Call Active' : 'Voice Call Active',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AppColors.onWell,
                  ),
                ),
                Text(
                  controller.callState == EchoCallState.connected
                      ? _formatDuration(controller.callDuration)
                      : controller.callState.label,
                  style: AppColors.monoStyle(
                    fontSize: 12,
                    color: AppColors.metalMid,
                  ),
                ),
              ],
            ),
          ),
          TactileKey(
            minHeight: 48,
            onPressed: controller.restoreCall,
            child: const Text('Return'),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'End Call',
            icon: const Icon(
              Icons.call_end_rounded,
              color: AppColors.dangerOnWell,
            ),
            onPressed: controller.endActiveCall,
          ),
        ],
      ),
    );
  }
}
