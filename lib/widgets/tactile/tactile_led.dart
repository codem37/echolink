import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Hardware LED status indicator always paired with a text label (never color alone).
class TactileLed extends StatelessWidget {
  const TactileLed({
    super.key,
    required this.label,
    required this.active,
    this.color = AppColors.success,
    this.textColor,
    this.dotSize = 9,
  });

  final String label;
  final bool active;
  final Color color;
  final Color? textColor;
  final double dotSize;

  @override
  Widget build(BuildContext context) {
    final ledColor = active ? color : AppColors.textSecondary;
    final fg = textColor ?? (active ? color : AppColors.textSecondary);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.wellBackground,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: active ? color.withValues(alpha: 0.7) : AppColors.border,
        ),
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
                        color: color.withValues(alpha: 0.7),
                        blurRadius: 6,
                        spreadRadius: 1,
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
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
