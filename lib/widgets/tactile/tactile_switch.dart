import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';

/// Physical hardware slide/rocker switch with a recessed track, raised thumb,
/// and 48dp minimum touch target.
class TactileSwitch extends StatelessWidget {
  const TactileSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor = AppColors.accent,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final disableAnimations = MediaQuery.of(context).disableAnimations;

    return Semantics(
      toggled: value,
      enabled: enabled,
      label: semanticLabel,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: enabled
            ? () {
                HapticFeedback.lightImpact();
                onChanged!(!value);
              }
            : null,
        child: Container(
          constraints: const BoxConstraints(minWidth: 56, minHeight: 48),
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 140),
            width: 52,
            height: 30,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColors.wellBackground,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: value && enabled ? activeColor : AppColors.border,
                width: 1.2,
              ),
            ),
            child: AnimatedAlign(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: !enabled
                      ? AppColors.textSecondary.withValues(alpha: 0.4)
                      : (value ? activeColor : AppColors.surfaceElevated),
                  border: Border.all(
                    color: value && enabled
                        ? activeColor
                        : AppColors.surfaceHighlight,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: AppColors.surfaceShadow,
                      offset: Offset(0, 2),
                      blurRadius: 3,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hardware toggle row combining title/subtitle with [TactileSwitch].
class TactileSwitchTile extends StatelessWidget {
  const TactileSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.activeColor = AppColors.accent,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        TactileSwitch(
          value: value,
          onChanged: onChanged,
          activeColor: activeColor,
          semanticLabel: title,
        ),
      ],
    );
  }
}
