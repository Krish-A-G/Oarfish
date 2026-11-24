import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_theme.dart';

class QuickMenuHoldButton extends StatefulWidget {
  final VoidCallback onActivated;
  final bool hapticsEnabled;
  final bool isMenuOpen;

  const QuickMenuHoldButton({
    super.key,
    required this.onActivated,
    this.hapticsEnabled = true,
    this.isMenuOpen = false,
  });

  @override
  State<QuickMenuHoldButton> createState() => _QuickMenuHoldButtonState();
}

class _QuickMenuHoldButtonState extends State<QuickMenuHoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _holdController;
  Timer? _holdTimer;
  bool _isHolding = false;

  // Visual size: 38px (noticeably smaller than 42-46px action buttons)
  static const double _visualSize = 38.0;
  // Hit-test target: 48x48px for comfortable touch interaction
  static const double _hitTargetSize = 48.0;

  @override
  void initState() {
    super.initState();
    _holdController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000), // Exactly 1-second continuous hold
    );
  }

  @override
  void didUpdateWidget(covariant QuickMenuHoldButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isMenuOpen && !oldWidget.isMenuOpen) {
      _cancelHold();
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _holdController.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (widget.isMenuOpen) return;
    _holdTimer?.cancel();

    setState(() => _isHolding = true);
    if (widget.hapticsEnabled) {
      HapticFeedback.selectionClick();
    }

    _holdController.forward(from: 0.0);

    _holdTimer = Timer(const Duration(milliseconds: 1000), () {
      if (!mounted || !_isHolding) return;
      if (widget.hapticsEnabled) {
        HapticFeedback.heavyImpact();
      }
      _cancelHold();
      widget.onActivated();
    });
  }

  void _onPointerUp(PointerUpEvent event) {
    _cancelHold();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _cancelHold();
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_isHolding || _holdController.value > 0.0) {
      if (mounted) {
        setState(() => _isHolding = false);
      } else {
        _isHolding = false;
      }
      _holdController.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: SizedBox(
        width: _hitTargetSize,
        height: _hitTargetSize,
        child: Center(
          child: AnimatedBuilder(
            animation: _holdController,
            builder: (context, child) {
              final progress = _holdController.value;
              final scale = _isHolding ? 0.95 + (progress * 0.06) : 1.0;

              return Transform.scale(
                scale: scale,
                child: SizedBox(
                  width: _visualSize,
                  height: _visualSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Thin circular progress ring (tracks 1-second hold)
                      CustomPaint(
                        size: const Size(_visualSize, _visualSize),
                        painter: _ProgressRingPainter(
                          progress: progress,
                          trackColor: AppTheme.cardBorder.withValues(alpha: 0.35),
                          progressColor: AppTheme.primaryOrange,
                        ),
                      ),

                      // Discreet system-style button core
                      Container(
                        width: _visualSize - 6,
                        height: _visualSize - 6,
                        decoration: BoxDecoration(
                          color: _isHolding
                              ? AppTheme.surfaceElevated.withValues(alpha: 0.95)
                              : const Color(0xFF16161B).withValues(alpha: 0.75),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _isHolding
                                ? AppTheme.primaryOrange.withValues(alpha: 0.8)
                                : AppTheme.cardBorder.withValues(alpha: 0.6),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: _isHolding
                                  ? AppTheme.primaryOrange.withValues(alpha: 0.25)
                                  : Colors.black45,
                              blurRadius: _isHolding ? 6 : 3,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Icon(
                            Icons.menu_rounded,
                            size: 18,
                            color: _isHolding
                                ? AppTheme.primaryOrange
                                : AppTheme.textSecondary.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ProgressRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color progressColor;

  _ProgressRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 3) / 2;

    // Track circle
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, radius, trackPaint);

    // Active progress arc
    if (progress > 0.0) {
      final progressPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;

      const startAngle = -math.pi / 2;
      final sweepAngle = 2 * math.pi * progress;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
