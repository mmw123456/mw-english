import 'dart:math' as math;

import 'package:flutter/physics.dart' show Simulation, SpringSimulation, Tolerance;
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/liquid_glass.dart';

/// 首页任务卡的进度环（兼容日间 A / 夜间 D）。
class ProgressRing extends StatefulWidget {
  const ProgressRing({
    required this.value,
    this.size = ProgressRing.diameter,
    this.strokeWidth = ProgressRing.stroke,
    this.child,
    super.key,
  });

  final double value;
  final double size;
  final double strokeWidth;
  final Widget? child;

  static const double diameter = 176;
  static const double stroke = 14;

  /// 日间默认轨道色（保留常量兼容旧测试）。
  static const Color track = Color(0x1A0B0C10);

  static const Tolerance tolerance = Tolerance(
    distance: 0.0005,
    velocity: 0.002,
  );

  @visibleForTesting
  static Simulation simulation(double from, double to) => SpringSimulation(
        LiquidGlass.spring,
        from,
        to,
        0,
        tolerance: tolerance,
      );

  @override
  State<ProgressRing> createState() => _ProgressRingState();
}

class _ProgressRingState extends State<ProgressRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static double _clamp(double v) => v.clamp(0.0, 1.0);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 0);
    final target = _clamp(widget.value);
    if (target > 0) {
      _controller.animateWith(ProgressRing.simulation(0, target));
    }
  }

  @override
  void didUpdateWidget(covariant ProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;

    final from = _clamp(_controller.value);
    final to = _clamp(widget.value);
    if ((to - from).abs() < 0.0001 || MediaQuery.disableAnimationsOf(context)) {
      _controller.value = to;
      return;
    }
    _controller.animateWith(ProgressRing.simulation(from, to));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return CustomPaint(
            painter: ProgressRingPainter(
              progress: _clamp(_controller.value),
              strokeWidth: widget.strokeWidth,
              color: p.ringOrange,
              trackColor: p.ringTrack,
            ),
            child: child,
          );
        },
        child: Center(child: widget.child),
      ),
    );
  }
}

@visibleForTesting
class ProgressRingPainter extends CustomPainter {
  const ProgressRingPainter({
    required this.progress,
    required this.strokeWidth,
    this.color = AppColors.ringOrange,
    this.trackColor = ProgressRing.track,
  });

  final double progress;
  final double strokeWidth;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide - strokeWidth) / 2;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );

    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..color = trackColor,
    );

    if (progress <= 0) return;

    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(ProgressRingPainter old) =>
      old.progress != progress ||
      old.strokeWidth != strokeWidth ||
      old.color != color ||
      old.trackColor != trackColor;
}
