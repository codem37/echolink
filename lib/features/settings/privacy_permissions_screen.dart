import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/tactile/tactile.dart';

/// Screen 9: Privacy and Permissions.
class PrivacyPermissionsScreen extends StatefulWidget {
  const PrivacyPermissionsScreen({super.key});

  @override
  State<PrivacyPermissionsScreen> createState() =>
      _PrivacyPermissionsScreenState();
}

class _PrivacyPermissionsScreenState extends State<PrivacyPermissionsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctrl = context.read<AppController>();
      ctrl.refreshPermissions();
      ctrl.refreshLocationPermissions();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final perms = controller.permissions;

    return Scaffold(
      appBar: AppBar(title: const Text('Privacy & Permissions')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TactilePanel(
              padding: const EdgeInsets.all(20),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'RUNTIME PERMISSIONS',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _PermissionTile(
                      icon: Icons.mic_rounded,
                      title: 'Microphone',
                      subtitle: 'Used only when Person A taps Start Sharing.',
                      granted: perms.microphoneGranted,
                      onRequest: controller.requestMicrophonePermission,
                    ),
                    const Divider(height: 20),
                    _PermissionTile(
                      icon: Icons.videocam_rounded,
                      title: 'Camera',
                      subtitle: 'Used only during Video Calls when camera is on.',
                      granted: perms.cameraGranted,
                      onRequest: controller.requestCameraPermission,
                    ),
                    const Divider(height: 20),
                    _PermissionTile(
                      icon: Icons.location_on_rounded,
                      title: 'Location',
                      subtitle:
                          'Used only when you tap Share Location on the Map tab.',
                      granted: controller.locationPermissionStatus?.foregroundGranted ??
                          false,
                      onRequest: controller.requestLocationPermission,
                    ),
                    const Divider(height: 20),
                    _PermissionTile(
                      icon: Icons.notifications_active_outlined,
                      title: 'Ongoing Notification (Android)',
                      subtitle:
                          'Displays active microphone indicator & Stop button.',
                      granted: perms.notificationsGranted,
                      onRequest: controller.requestNotificationPermission,
                    ),
                    const Divider(height: 20),
                    _PermissionTile(
                      icon: Icons.bluetooth_audio_rounded,
                      title: 'Bluetooth Audio',
                      subtitle: 'Routes audio to paired headsets when available.',
                      granted: perms.bluetoothGranted,
                      onRequest: controller.requestBluetoothPermission,
                    ),
                    const SizedBox(height: 16),
                    TactileKey(
                      onPressed: controller.openAppSettings,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.open_in_new_rounded, size: 18),
                          SizedBox(width: 8),
                          Text('Open System App Settings'),
                        ],
                      ),
                    ),
                  ],
                ),
            ),
            const SizedBox(height: 16),
            TactilePanel(
              padding: const EdgeInsets.all(20),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'CONSENT & PLATFORM GUARANTEES',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                    SizedBox(height: 12),
                    Text(
                      '• Person B can never activate Person A\'s microphone remotely.\n'
                      '• No audio is recorded, cached, or stored in Firestore or Cloud Storage.\n'
                      '• Android and iOS may suspend or terminate background audio due to OS power policies, calls, or Siri interruptions.\n'
                      '• Either user can unpair at any time to revoke signaling access immediately.',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13.5,
                        height: 1.55,
                      ),
                    ),
                  ],
                ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.onRequest,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;
  final Future<void> Function() onRequest;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          color: granted ? AppColors.accent : AppColors.textSecondary,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        granted
            ? const TactileLed(
                label: 'Granted',
                active: true,
                color: AppColors.success,
              )
            : TactileKey(
                minHeight: 48,
                onPressed: onRequest,
                child: const Text('Grant'),
              ),
      ],
    );
  }
}
