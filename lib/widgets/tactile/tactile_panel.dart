import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Rounded card with a soft top-lit tint.
class TactilePanel extends StatelessWidget {
  const TactilePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 22,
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
    final base =
        color ?? (elevated ? AppColors.surfaceElevated : AppColors.surface);
    return Material(
      color: base,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(color: borderColor ?? AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.accent.withValues(alpha: 0.08),
              Colors.transparent,
            ],
          ),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Inset container for readouts and status details.
class TactileWell extends StatelessWidget {
  const TactileWell({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.borderRadius = 16,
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
        border: Border.all(color: borderColor ?? AppColors.wellBorder),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: AppColors.onWell),
        child: IconTheme.merge(
          data: const IconThemeData(color: AppColors.onWell),
          child: child,
        ),
      ),
    );
  }
}
