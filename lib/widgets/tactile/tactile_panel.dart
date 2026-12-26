import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Raised hardware chassis panel with a subtle light top edge and soft bottom shadow.
class TactilePanel extends StatelessWidget {
  const TactilePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 18,
    this.color,
    this.borderColor,
    this.elevated = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final bg = color ?? (elevated ? AppColors.surfaceElevated : AppColors.surface);
    final edge = borderColor ?? AppColors.border;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: const [
          BoxShadow(
            color: AppColors.surfaceShadow,
            offset: Offset(0, 4),
            blurRadius: 10,
          ),
        ],
      ),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(borderRadius),
          side: BorderSide(color: edge, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: (borderColor ?? AppColors.surfaceHighlight)
                    .withValues(alpha: 0.7),
                width: 1,
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Recessed hardware well for readouts, coordinates, timers, and status strips.
class TactileWell extends StatelessWidget {
  const TactileWell({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.borderRadius = 12,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.wellBackground,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ?? AppColors.wellBorder,
          width: 1,
        ),
        boxShadow: const [
          BoxShadow(
            color: AppColors.surfaceShadow,
            offset: Offset(0, 1),
            blurRadius: 2,
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Recessed monospace readout widget for numeric values (timers, coordinates, quotas).
class TactileReadout extends StatelessWidget {
  const TactileReadout({
    super.key,
    required this.value,
    this.label,
    this.valueColor = AppColors.textPrimary,
    this.fontSize = 14,
  });

  final String value;
  final String? label;
  final Color valueColor;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return TactileWell(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null) ...[
            Text(
              label!,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
          ],
          Text(
            value,
            style: AppColors.monoStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
