import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';

/// Flat modern action button with subtle press scale and hairline border.
class TactileKey extends StatefulWidget {
  const TactileKey({
    super.key,
    required this.onPressed,
    required this.child,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.borderRadius = 12,
    this.minHeight = 48,
    this.minWidth = 48,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.tooltip,
    this.semanticLabel,
    this.isPrimary = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;
  final double borderRadius;
  final double minHeight;
  final double minWidth;
  final EdgeInsetsGeometry padding;
  final String? tooltip;
  final String? semanticLabel;
  final bool isPrimary;

  @override
  State<TactileKey> createState() => _TactileKeyState();
}

class _TactileKeyState extends State<TactileKey> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final disableAnimations = MediaQuery.of(context).disableAnimations;

    final baseBg = widget.backgroundColor ??
        (widget.isPrimary ? AppColors.accent : AppColors.surfaceElevated);
    final baseFg = widget.foregroundColor ??
        (widget.isPrimary ? AppColors.onAccent : AppColors.textPrimary);
    final edgeColor = widget.borderColor ??
        (widget.isPrimary ? AppColors.accent : AppColors.border);

    final bg = enabled ? baseBg : AppColors.surfaceElevated.withValues(alpha: 0.45);
    final fg = enabled ? baseFg : AppColors.textMuted;
    final border = enabled ? edgeColor : AppColors.border.withValues(alpha: 0.5);

    Widget keyBody = Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: widget.minHeight,
          minWidth: widget.minWidth,
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled
              ? (_) {
                  HapticFeedback.selectionClick();
                  _setPressed(true);
                }
              : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          onTap: widget.onPressed,
          child: AnimatedScale(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 90),
            scale: (enabled && _pressed) ? 0.97 : 1.0,
            child: AnimatedContainer(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 90),
              padding: widget.padding,
              decoration: BoxDecoration(
                color: bg,
                gradient: enabled && widget.isPrimary && widget.backgroundColor == null
                    ? AppColors.brand
                    : null,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                border: Border.all(color: border, width: 1),
              ),
              child: IconTheme(
                data: IconThemeData(color: fg, size: 18),
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    color: fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      keyBody = Tooltip(message: widget.tooltip!, child: keyBody);
    }
    return keyBody;
  }
}

/// Clean segmented pill selector.
class TactileLatchingKeys<T> extends StatelessWidget {
  const TactileLatchingKeys({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<({T value, String label, IconData? icon})> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.wellBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in options) ...[
            _LatchKeyItem<T>(
              label: opt.label,
              icon: opt.icon,
              isSelected: opt.value == selected,
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(opt.value);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _LatchKeyItem<T> extends StatelessWidget {
  const _LatchKeyItem({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.surfaceElevated
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: isSelected ? AppColors.border : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: isSelected
                      ? AppColors.accent
                      : AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSelected
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
