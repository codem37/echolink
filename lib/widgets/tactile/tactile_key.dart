import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';

/// Physical hardware key that visibly depresses ~2px on press with light haptic
/// feedback, and flattens when disabled.
class TactileKey extends StatefulWidget {
  const TactileKey({
    super.key,
    required this.onPressed,
    required this.child,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.borderRadius = 14,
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
        (widget.isPrimary ? AppColors.background : AppColors.textPrimary);
    final edgeColor = widget.borderColor ??
        (widget.isPrimary ? AppColors.accent : AppColors.border);

    final bg = enabled ? baseBg : AppColors.surface;
    final fg = enabled ? baseFg : AppColors.textSecondary.withValues(alpha: 0.6);
    final border = enabled
        ? edgeColor
        : AppColors.border.withValues(alpha: 0.5);

    final travelY = (enabled && _pressed) ? 2.0 : 0.0;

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
                  HapticFeedback.lightImpact();
                  _setPressed(true);
                }
              : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 75),
            transform: Matrix4.translationValues(0, travelY, 0),
            padding: widget.padding,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(color: border, width: 1),
              boxShadow: enabled && !_pressed
                  ? const [
                      BoxShadow(
                        color: AppColors.surfaceShadow,
                        offset: Offset(0, 3),
                        blurRadius: 4,
                      ),
                    ]
                  : null,
            ),
            child: IconTheme(
              data: IconThemeData(color: fg, size: 18),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: fg,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
                child: widget.child,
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

/// Segmented latching hardware key strip.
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
        borderRadius: BorderRadius.circular(14),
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
                HapticFeedback.lightImpact();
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
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppColors.accent : Colors.transparent,
            ),
            boxShadow: isSelected
                ? null
                : const [
                    BoxShadow(
                      color: Colors.transparent,
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: isSelected ? AppColors.accent : AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? AppColors.accent : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
