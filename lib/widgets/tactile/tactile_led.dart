import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Clean status badge pill with a glowing dot indicator and label.
class TactileLed extends StatelessWidget {
  const TactileLed({
    super.key,
    required this.label,
    required this.active,
    this.color = AppColors.success,
    this.textColor,
    this.dotSize = 7,
  });

  final String label;
  final bool active;
  final Color color;
  final Color? textColor;
  final double dotSize;

  @override
  Widget build(BuildContext context) {
    final ledColor = active ? color : AppColors.textMuted;
    final fg = textColor ?? (active ? color : AppColors.textSecondary);
    final bg = active
        ? color.withValues(alpha: 0.12)
        : AppColors.surfaceElevated;
    final border = active
        ? color.withValues(alpha: 0.35)
        : AppColors.border;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: dotSize,
            height: dotSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: ledColor,
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.6),
                        blurRadius: 6,
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
