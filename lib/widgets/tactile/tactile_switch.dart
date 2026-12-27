import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';

/// Minimal modern toggle switch with crisp 48dp touch target.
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
                HapticFeedback.selectionClick();
                onChanged!(!value);
              }
            : null,
        child: Container(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 140),
            width: 46,
            height: 26,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value && enabled
                  ? activeColor
                  : AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: value && enabled ? activeColor : AppColors.border,
                width: 1,
              ),
            ),
            child: AnimatedAlign(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: !enabled
                      ? AppColors.textMuted
                      : (value ? AppColors.onAccent : AppColors.textPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Toggle row combining title/subtitle with [TactileSwitch].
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
                    fontSize: 12.5,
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
