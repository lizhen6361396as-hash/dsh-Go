import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'eva_console_widgets.dart';
import 'eva_theme.dart';

/// 2×3 6-cell EVA tactical LED status matrix (maps cleanly to the 6 Antigravity guard checks
/// or live system telemetry cells, matching the EVA Console React component library).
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

/// Compact EVA Neural Sync Oscilloscope Waveform strip (`神经同步推演中`).
/// Used during active AI thinking/tool execution in Chat and sci-fi telemetry in NERV 指挥部.
/// Runs cleanly via CustomPainter with zero BackdropFilter and 0 FPS when not visible.
class EvaSyncOscilloscopeStrip extends StatelessWidget {
  const EvaSyncOscilloscopeStrip({
    super.key,
    required this.label,
    required this.accent,
    this.height = 38,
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
      fillColor: const Color(0xFF0E1118).withValues(alpha: 0.94),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _OscilloscopeWavePainter(primary: accent),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomLeft,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    color: const Color(0xFF0E1118).withValues(alpha: 0.85),
                    child: Text(
                      '$code · $label',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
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

class _OscilloscopeWavePainter extends CustomPainter {
  const _OscilloscopeWavePainter({required this.primary});

  final Color primary;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.44;

    // Subtle horizontal calibration baseline
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = primary.withValues(alpha: 0.20)
        ..strokeWidth = 0.65,
    );

    // Primary harmonic EEG-like sync pulse
    final wave = Path();
    final harmonic = Path();
    const steps = 64;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final env = math.exp(-math.pow((t - 0.46) * 3.4, 2)) + 0.45 * math.exp(-math.pow((t - 0.78) * 5.2, 2));
      final y1 = midY - math.sin(t * math.pi * 15.0) * size.height * 0.34 * env;
      final y2 = midY + math.cos(t * math.pi * 11.0) * size.height * 0.22 * env;
      if (i == 0) {
        wave.moveTo(x, y1);
        harmonic.moveTo(x, y2);
      } else {
        wave.lineTo(x, y1);
        harmonic.lineTo(x, y2);
      }
    }

    // Soft glow stroke
    canvas.drawPath(
      wave,
      Paint()
        ..color = primary.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeJoin = StrokeJoin.round,
    );
    // Secondary red-orange harmonic
    canvas.drawPath(
      harmonic,
      Paint()
        ..color = const Color(0xFFE22B23).withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeJoin = StrokeJoin.round,
    );
    // Crisp bright amber core wave
    canvas.drawPath(
      wave,
      Paint()
        ..color = const Color(0xFFFFD166)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _OscilloscopeWavePainter old) => old.primary != primary;
}

/// Authentic NERV `PROCESS 01 → 02 → 03 → 04` hexagonal milestone stepper
/// (`接收 -> 校验 -> 执行 -> 复盘`), inspired by NERV technical visual architecture.
class EvaProcessStepStrip extends StatelessWidget {
  const EvaProcessStepStrip({
    super.key,
    required this.activeStep,
    required this.tokens,
    this.labels = const ['接收', '校验', '执行', '复盘'],
  });

  /// 0-based active index (`0..3`).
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
                        fontSize: 10,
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
                  fontSize: 10.5,
                  fontWeight: i <= activeStep ? FontWeight.w800 : FontWeight.w500,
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
