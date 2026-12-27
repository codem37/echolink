import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_theme.dart';
import '../models/session_models.dart';
import 'tactile/tactile.dart';

enum LinkStageMode {
  idle,
  partnerReady,
  connecting,
  connected,
  muted,
  interrupted,
}

/// Visual link stage showing both paired users and state-driven audio link.
class LinkStage extends StatefulWidget {
  const LinkStage({
    super.key,
    required this.myName,
    required this.partnerName,
    required this.isTransmitterRole,
    required this.isSharing,
    required this.isListening,
    required this.isTwoWayMicActive,
    required this.isMuted,
    required this.partnerSharing,
    required this.phase,
    required this.statusLine,
    this.errorLine,
    this.toneSentTick = 0,
  });

  final String myName;
  final String partnerName;
  final bool isTransmitterRole;
  final bool isSharing;
  final bool isListening;
  final bool isTwoWayMicActive;
  final bool isMuted;
  final bool partnerSharing;
  final WebRtcConnectionPhase phase;
  final String statusLine;
  final String? errorLine;
  final int toneSentTick;

  @override
  State<LinkStage> createState() => _LinkStageState();
}

class _LinkStageState extends State<LinkStage> with TickerProviderStateMixin {
  late final AnimationController _loopController;
  late final AnimationController _toneController;

  LinkStageMode get _mode {
    if (widget.phase == WebRtcConnectionPhase.interrupted ||
        widget.phase == WebRtcConnectionPhase.failed) {
      return LinkStageMode.interrupted;
    }
    final active = widget.isSharing || widget.isListening;
    if (active && widget.isMuted) {
      return LinkStageMode.muted;
    }
    if (active &&
        (widget.phase == WebRtcConnectionPhase.connecting ||
            widget.phase == WebRtcConnectionPhase.reconnecting)) {
      return LinkStageMode.connecting;
    }
    if (active && widget.phase == WebRtcConnectionPhase.connected) {
      return LinkStageMode.connected;
    }
    if (active) {
      return LinkStageMode.connecting;
    }
    if (!widget.isTransmitterRole && widget.partnerSharing) {
      return LinkStageMode.partnerReady;
    }
    return LinkStageMode.idle;
  }

  bool get _needsLoopAnimation {
    final m = _mode;
    return m == LinkStageMode.partnerReady ||
        m == LinkStageMode.connecting ||
        m == LinkStageMode.connected;
  }

  @override
  void initState() {
    super.initState();
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _toneController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant LinkStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimations();
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    if (!disableAnimations && widget.toneSentTick > oldWidget.toneSentTick) {
      _toneController.forward(from: 0);
    }
  }

  void _syncAnimations() {
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    if (disableAnimations || !_needsLoopAnimation) {
      if (_loopController.isAnimating) {
        _loopController.stop();
      }
      _loopController.value = 0;
    } else if (!_loopController.isAnimating) {
      _loopController.repeat();
    }
  }

  @override
  void dispose() {
    _loopController.dispose();
    _toneController.dispose();
    super.dispose();
  }

  String _initialFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.substring(0, 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final mode = _mode;
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    final statusColor = switch (mode) {
      LinkStageMode.connected => AppColors.success,
      LinkStageMode.interrupted => AppColors.danger,
      LinkStageMode.partnerReady => AppColors.partner,
      LinkStageMode.connecting => AppColors.warning,
      LinkStageMode.muted => AppColors.warning,
      LinkStageMode.idle => AppColors.textSecondary,
    };

    return TactilePanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.statusLine,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TactileLed(
                label: switch (mode) {
                  LinkStageMode.connected => 'LIVE',
                  LinkStageMode.connecting => 'LINKING',
                  LinkStageMode.interrupted => 'PAUSED',
                  LinkStageMode.muted => 'MUTED',
                  LinkStageMode.partnerReady => 'READY',
                  LinkStageMode.idle => 'IDLE',
                },
                active: mode != LinkStageMode.idle,
                color: statusColor,
              ),
            ],
          ),
          const SizedBox(height: 16),
          AnimatedBuilder(
            animation: Listenable.merge([_loopController, _toneController]),
            builder: (context, _) {
              final loopT = disableAnimations ? 0.0 : _loopController.value;
              final toneT = disableAnimations ? 0.0 : _toneController.value;
              final toneActive = !disableAnimations && _toneController.isAnimating;
              final shakeDx = toneActive && toneT > 0.72
                  ? math.sin((toneT - 0.72) * math.pi * 12) * 5.0
                  : 0.0;

              return TactileWell(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: SizedBox(
                  height: 82,
                  child: Row(
                    children: [
                      _StageAvatar(
                        initial: _initialFor(widget.myName),
                        label: 'You',
                        ringColor: AppColors.accent,
                        badgeIcon: null,
                        pulseProgress: 0.0,
                      ),
                      Expanded(
                        child: CustomPaint(
                          size: const Size(double.infinity, 72),
                          painter: _LinkCurvePainter(
                            mode: mode,
                            loopProgress: loopT,
                            toneProgress: toneActive ? toneT : null,
                            outboundSpeaker: widget.isSharing,
                            inboundSpeaker:
                                widget.isListening || widget.isTwoWayMicActive,
                          ),
                          child: Center(
                            child: mode == LinkStageMode.connecting
                                ? Transform.rotate(
                                    angle: loopT * math.pi * 2,
                                    child: const Icon(
                                      Icons.sync_rounded,
                                      size: 18,
                                      color: AppColors.warning,
                                    ),
                                  )
                                : (mode == LinkStageMode.interrupted
                                    ? const Icon(
                                        Icons.warning_amber_rounded,
                                        size: 20,
                                        color: AppColors.danger,
                                      )
                                    : null),
                          ),
                        ),
                      ),
                      Transform.translate(
                        offset: Offset(shakeDx, 0),
                        child: _StageAvatar(
                          initial: _initialFor(widget.partnerName),
                          label: widget.partnerName,
                          ringColor: AppColors.partner,
                          badgeIcon: mode == LinkStageMode.muted
                              ? (widget.isTransmitterRole
                                  ? Icons.mic_off_rounded
                                  : Icons.volume_off_rounded)
                              : null,
                          pulseProgress:
                              mode == LinkStageMode.partnerReady ? loopT : 0.0,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (widget.errorLine != null && widget.errorLine!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              widget.errorLine!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.dangerInk, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _StageAvatar extends StatelessWidget {
  const _StageAvatar({
    required this.initial,
    required this.label,
    required this.ringColor,
    required this.badgeIcon,
    required this.pulseProgress,
  });

  final String initial;
  final String label;
  final Color ringColor;
  final IconData? badgeIcon;
  final double pulseProgress;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (pulseProgress > 0)
              Container(
                width: 48 + (pulseProgress * 18),
                height: 48 + (pulseProgress * 18),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: ringColor.withValues(
                      alpha: (1.0 - pulseProgress).clamp(0.0, 0.7),
                    ),
                    width: 2,
                  ),
                ),
              ),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.surfaceElevated,
                border: Border.all(color: ringColor, width: 2),
              ),
              alignment: Alignment.center,
              child: Text(
                initial,
                style: TextStyle(
                  color: ringColor,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (badgeIcon != null)
              Positioned(
                right: -4,
                bottom: -4,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.danger,
                  ),
                  child: Icon(
                    badgeIcon,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 72),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _LinkCurvePainter extends CustomPainter {
  _LinkCurvePainter({
    required this.mode,
    required this.loopProgress,
    required this.toneProgress,
    required this.outboundSpeaker,
    required this.inboundSpeaker,
  });

  final LinkStageMode mode;
  final double loopProgress;
  final double? toneProgress;
  final bool outboundSpeaker;
  final bool inboundSpeaker;

  Offset _quadPoint(Offset p0, Offset p1, Offset p2, double t) {
    final u = 1.0 - t;
    return Offset(
      u * u * p0.dx + 2 * u * t * p1.dx + t * t * p2.dx,
      u * u * p0.dy + 2 * u * t * p1.dy + t * t * p2.dy,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final start = Offset(8, size.height * 0.45);
    final end = Offset(size.width - 8, size.height * 0.45);
    final control = Offset(size.width * 0.5, size.height * 0.15);

    if (mode == LinkStageMode.muted) {
      final flatPaint = Paint()
        ..color = AppColors.border
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      canvas.drawLine(start, end, flatPaint);
    } else if (mode == LinkStageMode.interrupted) {
      final brokenPaint = Paint()
        ..color = AppColors.danger
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke;
      final midLeft = _quadPoint(start, control, end, 0.36);
      final midRight = _quadPoint(start, control, end, 0.64);
      canvas.drawLine(start, midLeft, brokenPaint);
      canvas.drawLine(midRight, end, brokenPaint);
    } else if (mode == LinkStageMode.idle || mode == LinkStageMode.partnerReady) {
      final dotPaint = Paint()
        ..color = mode == LinkStageMode.partnerReady
            ? AppColors.partner
            : AppColors.border
        ..style = PaintingStyle.fill;
      const dots = 12;
      for (var i = 0; i <= dots; i++) {
        final pt = _quadPoint(start, control, end, i / dots);
        canvas.drawCircle(pt, 2.0, dotPaint);
      }
    } else if (mode == LinkStageMode.connecting) {
      final dashPaint = Paint()
        ..color = AppColors.warning
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      const segments = 8;
      for (var i = 0; i < segments; i++) {
        final t0 = ((i / segments) + loopProgress) % 1.0;
        final t1 = (t0 + 0.06).clamp(0.0, 1.0);
        if (t1 > t0) {
          canvas.drawLine(
            _quadPoint(start, control, end, t0),
            _quadPoint(start, control, end, t1),
            dashPaint,
          );
        }
      }
    } else if (mode == LinkStageMode.connected) {
      final basePaint = Paint()
        ..color = AppColors.border
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
      canvas.drawPath(path, basePaint);

      if (outboundSpeaker) {
        _drawTravellingDots(canvas, start, control, end, AppColors.accent, false);
      }
      if (inboundSpeaker) {
        _drawTravellingDots(canvas, start, control, end, AppColors.partner, true);
      }
    }

    if (toneProgress != null) {
      final bellPt = _quadPoint(start, control, end, toneProgress!.clamp(0.0, 1.0));
      final glowPaint = Paint()
        ..color = AppColors.accent.withValues(alpha: 0.35)
        ..style = PaintingStyle.fill;
      final bellPaint = Paint()
        ..color = AppColors.accent
        ..style = PaintingStyle.fill;
      canvas.drawCircle(bellPt, 9, glowPaint);
      canvas.drawCircle(bellPt, 4.5, bellPaint);
    }
  }

  void _drawTravellingDots(
    Canvas canvas,
    Offset start,
    Offset control,
    Offset end,
    Color color,
    bool reverse,
  ) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (var i = 0; i < 3; i++) {
      var t = (loopProgress + (i / 3.0)) % 1.0;
      if (reverse) t = 1.0 - t;
      final pt = _quadPoint(start, control, end, t);
      canvas.drawCircle(pt, 3.8, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LinkCurvePainter oldDelegate) {
    return oldDelegate.mode != mode ||
        oldDelegate.loopProgress != loopProgress ||
        oldDelegate.toneProgress != toneProgress ||
        oldDelegate.outboundSpeaker != outboundSpeaker ||
        oldDelegate.inboundSpeaker != inboundSpeaker;
  }
}

/// Primary circular live control with animated ripple rings while active,
/// flanked by clean round Mute and Speaker/Earpiece buttons.
class TalkPrimaryControls extends StatefulWidget {
  const TalkPrimaryControls({
    super.key,
    required this.isLive,
    required this.isEnabled,
    required this.mainIcon,
    required this.mainLabel,
    required this.onMainPressed,
    required this.isMuted,
    required this.onMutePressed,
    required this.speakerOn,
    required this.onSpeakerPressed,
    this.muteIcon = Icons.mic_off_rounded,
    this.unmuteIcon = Icons.mic_rounded,
    this.muteTooltip = 'Mute',
    this.unmuteTooltip = 'Unmute',
  });

  final bool isLive;
  final bool isEnabled;
  final IconData mainIcon;
  final String mainLabel;
  final VoidCallback? onMainPressed;
  final bool isMuted;
  final VoidCallback? onMutePressed;
  final bool speakerOn;
  final VoidCallback onSpeakerPressed;
  final IconData muteIcon;
  final IconData unmuteIcon;
  final String muteTooltip;
  final String unmuteTooltip;

  @override
  State<TalkPrimaryControls> createState() => _TalkPrimaryControlsState();
}

class _TalkPrimaryControlsState extends State<TalkPrimaryControls>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rippleController;

  @override
  void initState() {
    super.initState();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRipple();
  }

  @override
  void didUpdateWidget(covariant TalkPrimaryControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRipple();
  }

  void _syncRipple() {
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    if (disableAnimations || !widget.isLive) {
      if (_rippleController.isAnimating) {
        _rippleController.stop();
      }
      _rippleController.value = 0;
    } else if (!_rippleController.isAnimating) {
      _rippleController.repeat();
    }
  }

  @override
  void dispose() {
    _rippleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.of(context).disableAnimations;
    final buttonColor = widget.isLive ? AppColors.danger : AppColors.accent;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _SmallRoundControl(
            tooltip: widget.isMuted ? widget.unmuteTooltip : widget.muteTooltip,
            icon: widget.isMuted ? widget.muteIcon : widget.unmuteIcon,
            active: widget.isMuted,
            activeColor: AppColors.danger,
            onPressed: widget.onMutePressed,
          ),
          const SizedBox(width: 24),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 96,
                height: 96,
                child: AnimatedBuilder(
                  animation: _rippleController,
                  builder: (context, child) {
                    final t = disableAnimations ? 0.0 : _rippleController.value;
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        if (widget.isLive && !disableAnimations) ...[
                          _RippleRing(progress: t, color: buttonColor),
                          _RippleRing(
                            progress: (t + 0.5) % 1.0,
                            color: buttonColor,
                          ),
                        ],
                        child!,
                      ],
                    );
                  },
                  child: HardwareTalkButton(
                    isLive: widget.isLive,
                    icon: widget.mainIcon,
                    label: widget.mainLabel,
                    showLabel: false,
                    onPressed: widget.isEnabled
                        ? () {
                            HapticFeedback.lightImpact();
                            widget.onMainPressed?.call();
                          }
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.mainLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(width: 24),
          _SmallRoundControl(
            tooltip: widget.speakerOn ? 'Switch to Earpiece' : 'Switch to Speaker',
            icon: widget.speakerOn
                ? Icons.volume_up_rounded
                : Icons.phone_in_talk_rounded,
            active: widget.speakerOn,
            activeColor: AppColors.accent,
            onPressed: widget.onSpeakerPressed,
          ),
        ],
      ),
    );
  }
}

class _RippleRing extends StatelessWidget {
  const _RippleRing({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final size = 76.0 + (progress * 24.0);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color.withValues(alpha: (1.0 - progress).clamp(0.0, 0.45)),
          width: 2,
        ),
      ),
    );
  }
}

class _SmallRoundControl extends StatelessWidget {
  const _SmallRoundControl({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.activeColor,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final Color activeColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: tooltip,
      button: true,
      child: IconButton.filledTonal(
        tooltip: tooltip,
        style: IconButton.styleFrom(
          minimumSize: const Size(52, 52),
          backgroundColor: active
              ? activeColor.withValues(alpha: 0.16)
              : AppColors.surfaceElevated,
          foregroundColor: active ? activeColor : AppColors.textPrimary,
          side: BorderSide(
            color: active
                ? activeColor.withValues(alpha: 0.45)
                : AppColors.border,
          ),
        ),
        icon: Icon(icon, size: 22),
        onPressed: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed!();
              },
      ),
    );
  }
}

/// Clean flat circular Talk/Stop button with soft glow when live.
class HardwareTalkButton extends StatelessWidget {
  const HardwareTalkButton({
    super.key,
    required this.isLive,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showLabel = true,
  });

  final bool isLive;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fill = !enabled
        ? AppColors.surfaceElevated
        : (isLive ? AppColors.danger : AppColors.accent);
    final fg = !enabled
        ? AppColors.textMuted
        : (isLive ? Colors.white : AppColors.onAccent);

    return Semantics(
      button: true,
      enabled: enabled,
      toggled: isLive,
      label: label,
      child: Tooltip(
        message: label,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onPressed,
                child: Ink(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fill,
                    gradient: enabled && !isLive ? AppColors.brand : null,
                    border: Border.all(
                      color: enabled ? fill : AppColors.border,
                      width: 1.5,
                    ),
                    boxShadow: enabled
                        ? [
                            BoxShadow(
                              color: fill.withValues(alpha: 0.35),
                              blurRadius: 18,
                            ),
                          ]
                        : null,
                  ),
                  child: Center(
                    child: Icon(icon, size: 32, color: fg),
                  ),
                ),
              ),
            ),
            if (showLabel) ...[
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
