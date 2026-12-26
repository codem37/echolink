import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import 'tactile/tactile.dart';

/// Animated emerald-green audio waveform bars for active transmit/receive states.
class AudioWaveformVisualizer extends StatefulWidget {
  const AudioWaveformVisualizer({
    super.key,
    required this.active,
    this.barCount = 24,
    this.height = 56,
    this.color = AppColors.accent,
  });

  final bool active;
  final int barCount;
  final double height;
  final Color color;

  @override
  State<AudioWaveformVisualizer> createState() =>
      _AudioWaveformVisualizerState();
}

class _AudioWaveformVisualizerState extends State<AudioWaveformVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    if (widget.active) {
      _controller.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    if (disableAnimations || !widget.active) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AudioWaveformVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    if (!disableAnimations && widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if ((disableAnimations || !widget.active) && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(widget.barCount, (index) {
              final phase = (_controller.value * 2 * math.pi) + (index * 0.45);
              final factor = widget.active
                  ? (0.28 + 0.72 * ((math.sin(phase) + 1) / 2))
                  : 0.16;
              return Container(
                width: 4,
                height: widget.height * factor,
                margin: const EdgeInsets.symmetric(horizontal: 2.2),
                decoration: BoxDecoration(
                  color: widget.active
                      ? widget.color
                      : AppColors.textMuted.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(99),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// Pill badge showing connection/permission/live status.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isActive =
        color != AppColors.textSecondary && color != AppColors.textMuted;
    return TactileLed(
      label: label,
      active: isActive,
      color: color,
    );
  }
}

/// Banner shown when Firebase is not yet configured on the build.
class LocalPreviewBanner extends StatelessWidget {
  const LocalPreviewBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return TactilePanel(
      elevated: true,
      borderRadius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: const Row(
        children: [
          Icon(Icons.info_outline, color: AppColors.accent, size: 18),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Local Preview Mode: Firebase is not configured yet. UI navigation works locally; add Firebase config to enable live accounts, pairing, and WebRTC audio.',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
