import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/echolink_widgets.dart';

/// Dedicated Share Location modal sheet allowing explicit start/stop
/// independent of voice and video calls.
class ShareLocationSheet extends StatelessWidget {
  const ShareLocationSheet({
    super.key,
    required this.onOpenMap,
  });

  final VoidCallback onOpenMap;

  String _formatUtc(DateTime? dt) {
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    final partnerName = (pair != null && user != null)
        ? pair.partnerNameForUid(user.uid)
        : 'your partner';
    final sharing = controller.isLocationSharing;
    final last = controller.lastLocationRecord;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.location_on_rounded, color: AppColors.accent),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Share Live Location',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: sharing ? 'ACTIVE' : 'STOPPED',
                  color: sharing ? AppColors.accent : AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              sharing
                  ? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
                      ? 'Your live GPS location is being shared with $partnerName (updates when you move 10m+).'
                      : 'Your live GPS location is being shared with $partnerName (adaptive 5–10s target interval when OS permits).')
                  : 'Share your live GPS location and route with $partnerName independently of voice or video calls.',
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            if (last != null) ...[
              Text(
                'Last GPS fix: ${last.latitude.toStringAsFixed(5)}, ${last.longitude.toStringAsFixed(5)} (±${last.accuracy.toStringAsFixed(0)}m)',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                'Captured: ${_formatUtc(last.recordedAt)} · Uploaded: ${_formatUtc(controller.lastLocationUploadedAt)}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          sharing ? AppColors.danger : AppColors.accent,
                      foregroundColor:
                          sharing ? Colors.white : const Color(0xFF04170B),
                    ),
                    onPressed: controller.isBusy
                        ? null
                        : () async {
                            if (sharing) {
                              await controller.stopLocationSharing();
                            } else {
                              await controller.startLocationSharing();
                            }
                          },
                    icon: Icon(
                      sharing
                          ? Icons.location_off_rounded
                          : Icons.my_location_rounded,
                    ),
                    label: Text(sharing ? 'Stop Sharing' : 'Start Sharing'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                onOpenMap();
              },
              icon: const Icon(Icons.map_outlined),
              label: const Text('View on Map'),
            ),
          ],
        ),
      ),
    );
  }
}
