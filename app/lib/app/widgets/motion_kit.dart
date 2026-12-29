import 'dart:math' as math;

import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/liquid_glass.dart';

/// 统一阻尼路由转场（替代生硬默认推页，尊重系统「减少动画」）。
class SmoothPageRoute<T> extends PageRouteBuilder<T> {
  SmoothPageRoute({required WidgetBuilder builder, super.settings})
      : super(
          transitionDuration: const Duration(milliseconds: 260),
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.disableAnimationsOf(context)) return child;
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.025),
                  end: Offset.zero,
                ).animate(curved),
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
                  child: child,
                ),
              ),
            );
          },
        );
}

/// 弹簧滑动底块分段切换器（覆盖模式切换、盲测口音、词库分层筛选）。
class SlidingSegmented<T> extends StatelessWidget {
  const SlidingSegmented({
    required this.items,
    required this.selected,
    required this.onChanged,
    this.minHeight = 40,
    super.key,
  });

  final List<({T value, String label, Key? key})> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final idx = items.indexWhere((e) => e.value == selected);
    final activeIdx = idx < 0 ? 0 : idx;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = items.isEmpty ? 1 : items.length;
          final slotW = constraints.maxWidth / count;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: disableAnim
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
                curve: Curves.easeOutBack,
                left: slotW * activeIdx,
                top: 0,
                bottom: 0,
                width: slotW,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.isDark ? p.primaryBtnBg : p.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: p.isDark ? p.primaryBtnBg : p.divider,
                      width: 0.5,
                    ),
                    boxShadow: p.isDark
                        ? null
                        : const [
                            BoxShadow(
                              color: Color(0x140B0C10),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == activeIdx,
                        label: items[i].label,
                        child: InkWell(
                          key: items[i].key,
                          onTap: () => onChanged(items[i].value),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            constraints: BoxConstraints(minHeight: minHeight),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              items[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                fontWeight: i == activeIdx
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: i == activeIdx
                                    ? (p.isDark
                                        ? p.primaryBtnFg
                                        : p.textPrimary)
                                    : p.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 主动回忆 3D 透视翻卡组件（`rotateY` 翻面，防背面文字镜像，尊重减少动画）。
class FlipCard3D extends StatefulWidget {
  const FlipCard3D({
    required this.flipped,
    required this.front,
    required this.back,
    super.key,
  });

  final bool flipped;
  final Widget front;
  final Widget back;

  @override
  State<FlipCard3D> createState() => _FlipCard3DState();
}

class _FlipCard3DState extends State<FlipCard3D>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.flipped ? 1.0 : 0.0,
  );

  @override
  void didUpdateWidget(covariant FlipCard3D oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flipped == widget.flipped) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = widget.flipped ? 1.0 : 0.0;
    } else if (widget.flipped) {
      _c.forward();
    } else {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.flipped ? widget.back : widget.front;
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_c.value);
        final angle = t * math.pi;
        final showBack = angle >= math.pi / 2;
        final m = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(showBack ? angle - math.pi : angle);
        return Transform(
          alignment: Alignment.center,
          transform: m,
          child: showBack ? widget.back : widget.front,
        );
      },
    );
  }
}

/// 斩词粒子轻散（移植自 `pow-particle-vanish-mit` 阻尼放射参数，克制 48 粒）。
class VanishParticleOverlay extends StatefulWidget {
  const VanishParticleOverlay({
    required this.triggerKey,
    this.onDone,
    super.key,
  });

  final int triggerKey;
  final VoidCallback? onDone;

  @override
  State<VanishParticleOverlay> createState() => _VanishParticleOverlayState();
}

class _VanishParticleOverlayState extends State<VanishParticleOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );
  late List<_VanishDot> _dots = _makeDots(1);

  static List<_VanishDot> _makeDots(int seed) {
    final rng = math.Random(seed * 7919 + 17);
    return List<_VanishDot>.generate(48, (i) {
      final fx = 0.08 + rng.nextDouble() * 0.84;
      final fy = 0.14 + rng.nextDouble() * 0.72;
      final ang = math.atan2(fy - 0.5, fx - 0.5) + (rng.nextDouble() - 0.5) * 0.9;
      final spd = 28.0 + rng.nextDouble() * 68.0;
      return _VanishDot(
        fx: fx,
        fy: fy,
        vx: math.cos(ang) * spd,
        vy: math.sin(ang) * spd - 16.0,
        radius: 2.0 + rng.nextDouble() * 3.0,
        born: rng.nextDouble() * 0.10,
        life: 0.50 + rng.nextDouble() * 0.34,
        colorIdx: i % 3,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onDone?.call();
      }
    });
  }

  @override
  void didUpdateWidget(covariant VanishParticleOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.triggerKey == widget.triggerKey || widget.triggerKey <= 0) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onDone?.call();
      return;
    }
    _dots = _makeDots(widget.triggerKey);
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          if (_c.value <= 0 || _c.value >= 1) return const SizedBox.shrink();
          return CustomPaint(
            painter: _VanishPainter(
              t: _c.value,
              dots: _dots,
              colors: [p.ringOrange, p.textPrimary, p.textTertiary],
            ),
            child: const SizedBox.expand(),
          );
        },
      ),
    );
  }
}

class _VanishDot {
  const _VanishDot({
    required this.fx,
    required this.fy,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.born,
    required this.life,
    required this.colorIdx,
  });

  final double fx;
  final double fy;
  final double vx;
  final double vy;
  final double radius;
  final double born;
  final double life;
  final int colorIdx;
}

class _VanishPainter extends CustomPainter {
  const _VanishPainter({
    required this.t,
    required this.dots,
    required this.colors,
  });

  final double t;
  final List<_VanishDot> dots;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    for (final d in dots) {
      final u = (t - d.born) / d.life;
      if (u <= 0 || u >= 1) continue;
      final a = (1 - u) * (1 - u);
      final x = d.fx * size.width + d.vx * u * 0.9;
      final y = d.fy * size.height + d.vy * u * 0.9 + 24 * u * u;
      paint.color = colors[d.colorIdx].withValues(alpha: a * 0.9);
      canvas.drawCircle(
        Offset(x, y),
        d.radius * (0.4 + 0.6 * (1 - u)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_VanishPainter old) => old.t != t;
}

/// 本轮结算微粒聚环显分（移植自 `particle-ring-score-reveal` 阻尼 `seat()` 公式）。
class ScoreRevealRing extends StatefulWidget {
  const ScoreRevealRing({
    required this.percent,
    this.label = '本轮通过率',
    this.size = 200,
    super.key,
  });

  final int percent;
  final String label;
  final double size;

  @override
  State<ScoreRevealRing> createState() => _ScoreRevealRingState();
}

class _ScoreRevealRingState extends State<ScoreRevealRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  late final List<_RingBead> _beads = _buildBeads();

  static List<_RingBead> _buildBeads() {
    const count = 72;
    return List<_RingBead>.generate(count, (i) {
      final f = i / count;
      final ang = -math.pi / 2 + f * math.pi * 2;
      final dist = 0.28 + (math.sin(i * 12.989) * 0.5 + 0.5) * 0.44;
      final a0 = ang + math.cos(i * 78.23) * 0.7;
      return _RingBead(
        f: f,
        ang: ang,
        sxRatio: math.cos(a0) * dist,
        syRatio: math.sin(a0) * dist,
        delay: f * 0.22 + (i % 5) * 0.025,
        radius: 2.6 + (i % 3) * 0.85,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = 1.0;
      } else {
        _c.forward(from: 0);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ScoreRevealRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.percent != widget.percent) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = 1.0;
      } else {
        _c.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final targetPct = widget.percent.clamp(0, 100);

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final tSec = _c.value * 1.2;
          final cProg = ((tSec - 0.1) / 0.85).clamp(0.0, 1.0);
          final shown = (targetPct * (1 - math.pow(1 - cProg, 3.2))).round();
          return CustomPaint(
            painter: _ScoreRingPainter(
              tSec: tSec,
              targetRatio: targetPct / 100.0,
              beads: _beads,
              activeColor: p.ringOrange,
              inactiveColor: p.accentBlue,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$shown%',
                    style: AppTheme.numeric(text.displaySmall).copyWith(
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.label,
                    style: text.labelSmall?.copyWith(color: p.textSecondary),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RingBead {
  const _RingBead({
    required this.f,
    required this.ang,
    required this.sxRatio,
    required this.syRatio,
    required this.delay,
    required this.radius,
  });

  final double f;
  final double ang;
  final double sxRatio;
  final double syRatio;
  final double delay;
  final double radius;
}

class _ScoreRingPainter extends CustomPainter {
  const _ScoreRingPainter({
    required this.tSec,
    required this.targetRatio,
    required this.beads,
    required this.activeColor,
    required this.inactiveColor,
  });

  final double tSec;
  final double targetRatio;
  final List<_RingBead> beads;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ringR = size.shortestSide * 0.38;
    const w = 7.4;
    const z = 0.72;
    final wd = w * math.sqrt(1 - z * z);
    final paint = Paint()..style = PaintingStyle.fill;

    for (final b in beads) {
      final dt = math.max(0.0, tSec - b.delay);
      final seat = tSec >= 1.19
          ? 1.0
          : (dt <= 0
              ? 0.0
              : 1 -
                  math.exp(-z * w * dt) *
                      (math.cos(wd * dt) + (z * w / wd) * math.sin(wd * dt)));
      final sx = center.dx + b.sxRatio * size.shortestSide;
      final sy = center.dy + b.syRatio * size.shortestSide;
      final tx = center.dx + math.cos(b.ang) * ringR;
      final ty = center.dy + math.sin(b.ang) * ringR;
      final active = b.f <= targetRatio;
      paint.color = (active ? activeColor : inactiveColor)
          .withValues(alpha: active ? 0.92 : 0.22);
      canvas.drawCircle(
        Offset(sx + (tx - sx) * seat, sy + (ty - sy) * seat),
        b.radius * (active ? 1.0 : 0.74),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ScoreRingPainter old) =>
      old.tSec != tSec ||
      old.targetRatio != targetRatio ||
      old.activeColor != activeColor;
}

/// 纯听音盲测同心声波脉冲 + 弧形倒计时按钮（移植自 `deep-sapphire-sonar-pulse`）。
class SonarPulseButton extends StatefulWidget {
  const SonarPulseButton({
    required this.active,
    required this.progress,
    required this.onTap,
    this.size = 160,
    super.key,
  });

  /// true = 正在播音或停顿倒计时中，发出柔和声波环。
  final bool active;

  /// 倒计时剩余比例 `0..1`（1 = 刚开始停顿，0 = 倒计时结束）。
  final double progress;

  final VoidCallback onTap;
  final double size;

  @override
  State<SonarPulseButton> createState() => _SonarPulseButtonState();
}

class _SonarPulseButtonState extends State<SonarPulseButton>
    with TickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final AnimationController _press = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncLoop();
  }

  @override
  void didUpdateWidget(covariant SonarPulseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _syncLoop();
  }

  void _syncLoop() {
    final disable = MediaQuery.disableAnimationsOf(context);
    if (widget.active && !disable) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) => CustomPaint(
              size: Size.square(widget.size),
              painter: _SonarPainter(
                phase: _pulse.value,
                active: widget.active && !MediaQuery.disableAnimationsOf(context),
                progress: widget.progress.clamp(0.0, 1.0),
                color: p.ringOrange,
                trackColor: p.divider,
              ),
            ),
          ),
          Listener(
            onPointerDown: (_) {
              if (!MediaQuery.disableAnimationsOf(context)) {
                _press.animateTo(1, duration: const Duration(milliseconds: 80));
              }
            },
            onPointerUp: (_) {
              if (!MediaQuery.disableAnimationsOf(context)) {
                _press.animateWith(
                  SpringSimulation(LiquidGlass.spring, _press.value, 0, 0),
                );
              }
            },
            onPointerCancel: (_) {
              _press.value = 0;
            },
            child: AnimatedBuilder(
              animation: _press,
              builder: (context, child) => Transform.scale(
                scale: 1 - 0.06 * _press.value,
                child: child,
              ),
              child: Semantics(
                button: true,
                label: '重播发音',
                child: InkWell(
                  key: const ValueKey('blind-replay'),
                  onTap: widget.onTap,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.primaryBtnBg,
                      border: Border.all(
                        color: p.isDark ? p.primaryBtnBg : p.primaryBtnBorder,
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.volume_up_rounded,
                      size: 32,
                      color: p.primaryBtnFg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SonarPainter extends CustomPainter {
  const _SonarPainter({
    required this.phase,
    required this.active,
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double phase;
  final bool active;
  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final arcR = size.shortestSide * 0.36;

    if (active) {
      final wavePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;
      for (var k = 0; k < 3; k++) {
        final ph = (phase + k / 3.0) % 1.0;
        final r = size.shortestSide * 0.24 + ph * size.shortestSide * 0.25;
        final a = (1 - ph) * (1 - ph) * 0.48;
        wavePaint.color = color.withValues(alpha: a);
        canvas.drawCircle(center, r, wavePaint);
      }
    }

    // 倒计时底轨与收拢弧
    final rect = Rect.fromCircle(center: center, radius: arcR);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = trackColor,
    );
    if (progress > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(_SonarPainter old) =>
      old.phase != phase ||
      old.active != active ||
      old.progress != progress ||
      old.color != color;
}
