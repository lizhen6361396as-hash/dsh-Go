import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'eva_console_widgets.dart';
import 'eva_theme.dart';

/// 2×3 6-cell EVA tactical LED status matrix.
class EvaSixCellGuardMatrix extends StatelessWidget {
  const EvaSixCellGuardMatrix({
    super.key,
    required this.activeCells,
    this.warnCells = 0,
    this.dangerCells = 0,
    this.cellWidth = 17,
    this.cellHeight = 11,
  });

  final int activeCells;
  final int warnCells;
  final int dangerCells;
  final double cellWidth;
  final double cellHeight;

  @override
  Widget build(BuildContext context) {
    const total = 6;
    Color colorFor(int i) {
      if (i < dangerCells) return const Color(0xFFE22B23);
      if (i < dangerCells + warnCells) return const Color(0xFFF5A623);
      if (i < dangerCells + warnCells + activeCells) return const Color(0xFF22C55E);
      return Colors.white.withValues(alpha: 0.14);
    }

    Widget cell(int i) {
      final c = colorFor(i);
      final lit = i < dangerCells + warnCells + activeCells;
      return Container(
        width: cellWidth,
        height: cellHeight,
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(2.2),
          border: Border.all(
            color: lit ? Colors.white.withValues(alpha: 0.30) : Colors.white.withValues(alpha: 0.12),
            width: 0.65,
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 3.5),
              cell(i),
            ],
          ],
        ),
        const SizedBox(height: 3.5),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 3; i < total; i++) ...[
              if (i > 3) const SizedBox(width: 3.5),
              cell(i),
            ],
          ],
        ),
      ],
    );
  }
}

/// Shared lifecycle-aware animation ticker that runs smoothly at 120Hz while visible and
/// automatically stops at 0 FPS when hidden (`TickerMode`), backgrounded, or reduced-motion.
class _EvaLifecyclePulse extends StatefulWidget {
  const _EvaLifecyclePulse({
    required this.duration,
    required this.enableMotion,
    required this.builder,
    this.reverse = false,
  });

  final Duration duration;
  final bool enableMotion;
  final bool reverse;
  final Widget Function(BuildContext context, double value) builder;

  @override
  State<_EvaLifecyclePulse> createState() => _EvaLifecyclePulseState();
}

class _EvaLifecyclePulseState extends State<_EvaLifecyclePulse>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: widget.duration);
  bool _appActive = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didUpdateWidget(covariant _EvaLifecyclePulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = widget.enableMotion && _appActive && _tickerEnabled && !reduce;
    if (run) {
      if (!_ctrl.isAnimating) _ctrl.repeat(reverse: widget.reverse);
    } else if (_ctrl.isAnimating) {
      _ctrl.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (ctx, _) => widget.builder(ctx, _ctrl.value),
    );
  }
}

/// Velon 2K glowing 3D wireframe terrain plate (`magi-terrain-bg.jpg`) enhanced with a
/// live 120Hz sweeping amber radar scan-beam (auto-pauses at 0 FPS when hidden/backgrounded).
class EvaAnimatedTerrainPanel extends StatelessWidget {
  const EvaAnimatedTerrainPanel({
    super.key,
    required this.syncLabel,
    required this.online,
    required this.enableMotion,
    this.height = 128,
    this.onTap,
  });

  final String syncLabel;
  final bool online;
  final bool enableMotion;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final amber = online ? const Color(0xFFF5A623) : const Color(0xFFE22B23);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  'assets/eva/magi-terrain-bg.jpg',
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                ),
                _EvaLifecyclePulse(
                  duration: const Duration(milliseconds: 4200),
                  enableMotion: enableMotion,
                  builder: (_, phase) => CustomPaint(
                    painter: _ScanBeamPainter(phase: phase, color: amber),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  top: 10,
                  child: _EvaLifecyclePulse(
                    duration: const Duration(milliseconds: 2400),
                    enableMotion: enableMotion && online,
                    reverse: true,
                    builder: (_, t) {
                      final liveRate = (98.2 + t * 0.5).toStringAsFixed(1);
                      final displayLabel = online && syncLabel.startsWith('SYNC 98.4%')
                          ? 'SYNC $liveRate% // 神經同步波形'
                          : syncLabel;
                      return Row(
                        children: [
                          Expanded(
                            child: Text(
                              displayLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 13.8,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.5,
                                color: Color(0xFFF6EFE0),
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          Text(
                            online ? 'LIVE' : 'WAIT',
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.0,
                              color: amber.withValues(alpha: 0.55 + 0.45 * t),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: amber.withValues(alpha: 0.45 + 0.55 * t),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Glowing CRT octagonal concurrency energy panel (`AGY X/2 · 并发安全`) with live 120Hz
/// subtle energy shimmer sweeping across the 9 glowing slanted bars (0 FPS when idle/hidden).
class EvaAnimatedEnergyPanel extends StatelessWidget {
  const EvaAnimatedEnergyPanel({
    super.key,
    required this.title,
    required this.tag,
    required this.fraction,
    required this.borderColor,
    required this.enableMotion,
    this.onTap,
  });

  final String title;
  final String tag;
  final double fraction;
  final Color borderColor;
  final bool enableMotion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return EvaOctagonalFrame(
      chamfer: 10,
      glow: true,
      borderColor: borderColor,
      fillColor: const Color(0xFF0C0F16),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.5,
                  color: Color(0xFFF6EFE0),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              Text(
                tag,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                  color: borderColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _EvaLifecyclePulse(
            duration: const Duration(milliseconds: 3400),
            enableMotion: enableMotion,
            builder: (_, phase) => EvaSlantedEnergyBar(
              fraction: fraction,
              segments: 9,
              height: 32,
              pulsePhase: enableMotion ? phase * 1.4 - 0.2 : -1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanBeamPainter extends CustomPainter {
  const _ScanBeamPainter({required this.phase, required this.color});

  final double phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final x = -size.width * 0.15 + phase * size.width * 1.30;
    final beam = Rect.fromLTWH(x - 36, 4, 72, size.height - 8);
    canvas.drawRect(
      beam,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            color.withValues(alpha: 0.14),
            color.withValues(alpha: 0.28),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 0.55, 1.0],
        ).createShader(beam),
    );
    canvas.drawLine(
      Offset(x, 6),
      Offset(x, size.height - 6),
      Paint()
        ..color = color.withValues(alpha: 0.45)
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _ScanBeamPainter old) => old.phase != phase || old.color != color;
}

/// Velon 2K glowing MAGI 4-hexagon core plate (`magi-triad-bg.jpg`) with live subtle breathing
/// core energy pulse when Hive nodes are active or awaiting decision.
class EvaAnimatedTriadPanel extends StatelessWidget {
  const EvaAnimatedTriadPanel({
    super.key,
    required this.title,
    required this.alert,
    required this.enableMotion,
    this.height = 114,
    this.onTap,
  });

  final String title;
  final bool alert;
  final bool enableMotion;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final glowColor = alert ? const Color(0xFFE22B23) : const Color(0xFFF5A623);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/eva/magi-triad-bg.jpg',
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
              _EvaLifecyclePulse(
                duration: const Duration(milliseconds: 2200),
                enableMotion: enableMotion,
                reverse: true,
                builder: (_, pulse) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.22, 0.14),
                      radius: 0.72,
                      colors: [
                        glowColor.withValues(alpha: 0.04 + 0.12 * pulse),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                top: 9,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 13.8,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                          color: alert ? const Color(0xFFFF7A6B) : const Color(0xFFF6EFE0),
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 15, color: glowColor.withValues(alpha: 0.85)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Velon 2K hard-sci-fi MAGI radar viewport (`magi-radar-viewport-bg.jpg`) with a live
/// 120Hz 360-degree rotating glowing amber radar sweep beam!
class EvaAnimatedRadarBackdrop extends StatelessWidget {
  const EvaAnimatedRadarBackdrop({
    super.key,
    required this.child,
    required this.enableMotion,
    required this.isDark,
  });

  final Widget child;
  final bool enableMotion;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: isDark ? 0.94 : 0.18,
              child: Image.asset(
                'assets/eva/magi-radar-viewport-bg.jpg',
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
            ),
          ),
          if (isDark)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: _EvaLifecyclePulse(
                    duration: const Duration(milliseconds: 5600),
                    enableMotion: enableMotion,
                    builder: (_, phase) => CustomPaint(
                      painter: _RadarSweepPainter(angle: phase * math.pi * 2),
                    ),
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class _RadarSweepPainter extends CustomPainter {
  const _RadarSweepPainter({required this.angle});

  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * 0.46;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.translate(-center.dx, -center.dy);

    final wedge = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 0.42,
        colors: [
          Colors.transparent,
          const Color(0xFFF5A623).withValues(alpha: 0.04),
          const Color(0xFFF5A623).withValues(alpha: 0.24),
        ],
      ).createShader(rect);
    canvas.drawArc(rect, 0, math.pi * 0.42, true, wedge);

    final leadAngle = math.pi * 0.42;
    canvas.drawLine(
      center,
      Offset(center.dx + radius * math.cos(leadAngle), center.dy + radius * math.sin(leadAngle)),
      Paint()
        ..color = const Color(0xFFFFD166).withValues(alpha: 0.65)
        ..strokeWidth = 1.2,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RadarSweepPainter old) => old.angle != angle;
}

/// Live rolling 120Hz EVA Neural Sync Oscilloscope Waveform strip (`神经同步推演中`).
/// Smoothly rolls dual-phase molten amber & crimson waves while AI thinks or executes tools;
/// automatically stops when hidden/backgrounded/reduced-motion (0 FPS idle).
class EvaSyncOscilloscopeStrip extends StatelessWidget {
  const EvaSyncOscilloscopeStrip({
    super.key,
    required this.label,
    required this.accent,
    this.height = 34,
    this.code = '02×00',
  });

  final String label;
  final Color accent;
  final double height;
  final String code;

  @override
  Widget build(BuildContext context) {
    return EvaOctagonalFrame(
      chamfer: 7,
      borderColor: accent,
      fillColor: const Color(0xFF0A0D13).withValues(alpha: 0.96),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: _EvaLifecyclePulse(
                  duration: const Duration(milliseconds: 1800),
                  enableMotion: true,
                  builder: (_, phase) => CustomPaint(
                    painter: _LiveOscilloscopePainter(primary: accent, phase: phase * math.pi * 2),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomLeft,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    color: const Color(0xFF0A0D13).withValues(alpha: 0.86),
                    child: Text(
                      '$code · $label',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 12.2,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                        color: Color(0xFFF6E7C8),
                      ),
                    ),
                  ),
                  const Spacer(),
                  EvaHazardStripe(width: 24, height: 7, color: accent.withValues(alpha: 0.85)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveOscilloscopePainter extends CustomPainter {
  const _LiveOscilloscopePainter({required this.primary, required this.phase});

  final Color primary;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.42;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = primary.withValues(alpha: 0.22)
        ..strokeWidth = 0.65,
    );

    final wave = Path();
    final harmonic = Path();
    const steps = 64;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final env = math.exp(-math.pow((t - 0.48) * 3.1, 2)) + 0.45 * math.exp(-math.pow((t - 0.80) * 5.0, 2));
      final y1 = midY - math.sin(t * math.pi * 14.0 - phase) * size.height * 0.36 * env;
      final y2 = midY + math.cos(t * math.pi * 10.0 - phase * 1.4) * size.height * 0.24 * env;
      if (i == 0) {
        wave.moveTo(x, y1);
        harmonic.moveTo(x, y2);
      } else {
        wave.lineTo(x, y1);
        harmonic.lineTo(x, y2);
      }
    }

    canvas.drawPath(
      wave,
      Paint()
        ..color = primary.withValues(alpha: 0.30)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      harmonic,
      Paint()
        ..color = const Color(0xFFE22B23).withValues(alpha: 0.60)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      wave,
      Paint()
        ..color = const Color(0xFFFFD166)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _LiveOscilloscopePainter old) => old.primary != primary || old.phase != phase;
}

/// Authentic NERV `PROCESS 01 → 02 → 03 → 04` hexagonal milestone stepper.
class EvaProcessStepStrip extends StatelessWidget {
  const EvaProcessStepStrip({
    super.key,
    required this.activeStep,
    required this.tokens,
    this.labels = const ['接收', '校验', '执行', '复盘'],
  });

  final int activeStep;
  final EvaThemeTokens tokens;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (int i = 0; i < labels.length; i++) ...[
          if (i > 0)
            Expanded(
              child: Container(
                height: 1.1,
                margin: const EdgeInsets.only(bottom: 16),
                color: i <= activeStep ? tokens.accentPrimary : tokens.hairline,
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CustomPaint(
                  painter: _MiniStepHexPainter(
                    fill: i <= activeStep ? tokens.accentPrimary : tokens.surface,
                    border: i <= activeStep ? tokens.accentPrimary : tokens.hairline,
                  ),
                  child: Center(
                    child: Text(
                      '0${i + 1}',
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                        color: i <= activeStep ? Colors.white : tokens.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                labels[i],
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 11.8,
                  fontWeight: i <= activeStep ? FontWeight.w900 : FontWeight.w700,
                  color: i <= activeStep ? tokens.textPrimary : tokens.textMuted,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _MiniStepHexPainter extends CustomPainter {
  const _MiniStepHexPainter({required this.fill, required this.border});

  final Color fill;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy) - 0.8;
    final path = Path();
    for (int i = 0; i < 6; i++) {
      final a = -math.pi / 2 + i * math.pi / 3;
      final pt = Offset(cx + r * math.cos(a), cy + r * math.sin(a));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniStepHexPainter old) => old.fill != fill || old.border != border;
}
