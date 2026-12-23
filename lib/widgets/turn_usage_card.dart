import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../models/turn_quota_status.dart';
import 'echolink_widgets.dart';

/// In-app monthly TURN relay usage meter displayed on Person A & Person B dashboards.
class TurnUsageCard extends StatelessWidget {
  const TurnUsageCard({
    super.key,
    required this.status,
    required this.endpointConfigured,
    this.onRefresh,
  });

  final TurnQuotaStatus? status;
  final bool endpointConfigured;
  final VoidCallback? onRefresh;

  String _formatUtcDate(DateTime dt) {
    final u = dt.toUtc();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${u.day} ${months[u.month - 1]} ${u.year} UTC';
  }

  String _formatUtcDateTime(DateTime? dt) {
    if (dt == null) return 'Never';
    final u = dt.toUtc();
    final hh = u.hour.toString().padLeft(2, '0');
    final mm = u.minute.toString().padLeft(2, '0');
    return '${_formatUtcDate(u)} · $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    if (!endpointConfigured) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              StatusPill(
                label: 'TURN QUOTA METER · STUN ONLY',
                color: AppColors.textSecondary,
                icon: Icons.data_usage_rounded,
              ),
              SizedBox(height: 8),
              Text(
                'Configure ECHOLINK_TURN_CREDENTIAL_URL to enable Cloudflare TURN relay and live 800 GB monthly usage tracking.',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final q = status;
    if (q == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Syncing monthly TURN relay usage...',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
              ),
              if (onRefresh != null)
                IconButton(
                  tooltip: 'Refresh TURN Usage',
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
            ],
          ),
        ),
      );
    }

    final Color stateColor;
    final String stateLabel;
    switch (q.warningLevel) {
      case TurnWarningLevel.green:
        stateColor = AppColors.accent;
        stateLabel = 'NORMAL';
        break;
      case TurnWarningLevel.orange:
        stateColor = AppColors.warning;
        stateLabel = 'WARNING';
        break;
      case TurnWarningLevel.red:
        stateColor = AppColors.danger;
        stateLabel = 'CRITICAL';
        break;
      case TurnWarningLevel.stopped:
        stateColor = AppColors.danger;
        stateLabel = 'TURN RELAY UNAVAILABLE';
        break;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                StatusPill(
                  label: 'TURN QUOTA · $stateLabel',
                  color: stateColor,
                  icon: Icons.data_usage_rounded,
                ),
                if (onRefresh != null)
                  IconButton(
                    tooltip: 'Refresh TURN Usage',
                    visualDensity: VisualDensity.compact,
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${q.usedGB.toStringAsFixed(2)} GB used',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Text(
                  '${q.remainingGB.toStringAsFixed(2)} GB left of ${q.monthlyLimitGB.toStringAsFixed(0)} GB',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: q.progressFraction,
                minHeight: 8,
                backgroundColor: AppColors.surfaceElevated,
                valueColor: AlwaysStoppedAnimation<Color>(stateColor),
              ),
            ),
            if (q.reason != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: stateColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: stateColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  q.reason!,
                  style: TextStyle(
                    color: q.warningLevel == TurnWarningLevel.orange
                        ? AppColors.warning
                        : const Color(0xFFFCA5A5),
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Resets: ${_formatUtcDate(q.resetAt)}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11.5,
                  ),
                ),
                Flexible(
                  child: Text(
                    'Synced: ${_formatUtcDateTime(q.lastUpdatedAt)}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
