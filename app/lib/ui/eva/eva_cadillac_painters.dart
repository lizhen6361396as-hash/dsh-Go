import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'eva_console_widgets.dart';

/// Cadillac 33" curved OLED brushed-titanium top canopy arch.
class EvaCadillacCanopyPainter extends CustomPainter {
  const EvaCadillacCanopyPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height - 1)
      ..quadraticBezierTo(size.width / 2, -2, size.width, size.height - 1);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..shader = const LinearGradient(
        colors: [Color(0x552A3446), Color(0xFFC3D2EB), Color(0x552A3446)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant EvaCadillacCanopyPainter oldDelegate) => false;
}

/// 120Hz Cadillac 9K OLED 270° Dual-Concentric Radial Tachometer Painter.
/// Sweeps ice-blue -> molten-amber -> crimson redline with precision ticks & perimeter laser needle.
class EvaCadillacTachometerPainter extends CustomPainter {
  const EvaCadillacTachometerPainter({required this.phase, required this.normNeedle});

  final double phase;
  final double normNeedle;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const cy = 122.0;
    final center = Offset(cx, cy);
    const rOuter = 114.0;
    const rArc = 104.0;
    const rInner = 95.0;
    const startRad = 135.0 * math.pi / 180.0;
    const sweepTotal = 270.0 * math.pi / 180.0;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: rOuter),
      startRad,
      sweepTotal,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFF444E60).withValues(alpha: 0.72),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: rInner),
      startRad,
      sweepTotal,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF303848).withValues(alpha: 0.55),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: rOuter + 3),
      startRad + sweepTotal * 0.84,
      sweepTotal * 0.16,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = const Color(0xFFE02A22).withValues(alpha: 0.85),
    );

    const ticks = 72;
    for (int i = 0; i <= ticks; i++) {
      final frac = i / ticks;
      final ang = startRad + sweepTotal * frac;
      final isMajor = i % 9 == 0;
      final isMid = i % 3 == 0;
      final active = frac <= normNeedle;
      final r0 = isMajor ? rOuter - 11.0 : (isMid ? rOuter - 7.0 : rOuter - 4.5);
      final r1 = isMajor ? rOuter + 1.0 : rOuter;
      Color col;
      if (frac >= 0.84) {
        col = active ? const Color(0xFFF0382E) : const Color(0xFF822622).withValues(alpha: 0.65);
      } else if (active) {
        col = frac < 0.45
            ? Color.lerp(const Color(0xFF96CDFF), const Color(0xFFF8B244), frac / 0.45)!
            : Color.lerp(const Color(0xFFF8B244), const Color(0xFFF2442C), (frac - 0.45) / 0.55)!;
      } else {
        col = (isMajor ? const Color(0xFF586276) : const Color(0xFF3A4252)).withValues(alpha: 0.65);
      }
      canvas.drawLine(
        Offset(cx + r0 * math.cos(ang), cy + r0 * math.sin(ang)),
        Offset(cx + r1 * math.cos(ang), cy + r1 * math.sin(ang)),
        Paint()
          ..color = col
          ..strokeWidth = isMajor ? 1.6 : 0.9,
      );
    }

    const segs = 36;
    for (int s = 0; s < segs; s++) {
      final f0 = normNeedle * (s / segs);
      final f1 = normNeedle * ((s + 1) / segs);
      final tail = math.pow(s / segs, 1.5).toDouble();
      final base = f1 < 0.38
          ? Color.lerp(const Color(0xFF56A8F5), const Color(0xFFF5A630), f1 / 0.38)!
          : Color.lerp(const Color(0xFFF5A630), const Color(0xFFEE2E24), (f1 - 0.38) / 0.62)!;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: rArc),
        startRad + sweepTotal * f0,
        sweepTotal * (f1 - f0) + 0.015,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.4
          ..color = base.withValues(alpha: 0.38 + 0.62 * tail),
      );
      if (tail > 0.35) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: rArc),
          startRad + sweepTotal * f0,
          sweepTotal * (f1 - f0) + 0.02,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 9.0
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
            ..color = base.withValues(alpha: 0.32 * tail),
        );
      }
    }

    for (int k = 0; k < 3; k++) {
      final offset = ((phase * 360.0 + k * 90.0) % 270.0) * math.pi / 180.0;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: rInner - 2.5),
        startRad + offset,
        0.22,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = const Color(0xFF82BEFF).withValues(alpha: 0.55),
      );
    }

    final nAng = startRad + sweepTotal * normNeedle;
    final p0 = Offset(cx + (rInner - 4) * math.cos(nAng), cy + (rInner - 4) * math.sin(nAng));
    final p1 = Offset(cx + (rOuter + 5) * math.cos(nAng), cy + (rOuter + 5) * math.sin(nAng));
    canvas.drawLine(
      p0,
      p1,
      Paint()
        ..color = const Color(0xFFFF5C3A).withValues(alpha: 0.85)
        ..strokeWidth = 6.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawLine(
      p0,
      p1,
      Paint()
        ..color = const Color(0xFFFFFCF6)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    final tip = Offset(cx + rArc * math.cos(nAng), cy + rArc * math.sin(nAng));
    canvas.drawCircle(
      tip,
      6.0,
      Paint()
        ..color = const Color(0xFFFFB95F).withValues(alpha: 0.82)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(tip, 2.3, Paint()..color = Colors.white);

    for (final (label, frac) in [('00', 0.0), ('25', 0.25), ('50', 0.50), ('75', 0.75), ('MAX', 1.0)]) {
      final a = startRad + sweepTotal * frac;
      final pt = Offset(cx + (rOuter + 12) * math.cos(a), cy + (rOuter + 12) * math.sin(a));
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: 'JetBrainsMono',
            fontSize: 8.2,
            fontWeight: FontWeight.w700,
            color: frac == 1.0 ? const Color(0xFFE84234) : const Color(0xFF7E8AA0),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pt.dx - tp.width / 2, pt.dy - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant EvaCadillacTachometerPainter old) =>
      old.phase != phase || old.normNeedle != normNeedle;
}

/// Left Cadillac Wing Pod: AGY Concurrency + Clash Lock + angled LED boost bar.
class EvaAgyWingPod extends StatelessWidget {
  const EvaAgyWingPod({super.key, required this.runningAgy, required this.phase, required this.onTap});

  final int runningAgy;
  final double phase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeSegs = runningAgy <= 0 ? 5 : (runningAgy >= 2 ? 9 : 7);
    final dotAlpha = 0.65 + 0.35 * math.sin(phase * 4 * math.pi);
    return EvaOctagonalFrame(
      chamfer: 9,
      borderColor: const Color(0xFF424E62),
      fillColor: const Color(0xFF0B0F17),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'AGY CONCURRENCY',
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 8.8,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: Color(0xFF8A96AC),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Text(
                '$runningAgy / 1',
                style: const TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFF8FAFF),
                ),
              ),
              const SizedBox(width: 7),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF34E09C).withValues(alpha: dotAlpha),
                ),
              ),
              const SizedBox(width: 4),
              const Expanded(
                child: Text(
                  'CLASH LOCK',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 8.6,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF3EDEA0),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 9,
            child: Row(
              children: [
                for (int i = 0; i < 10; i++) ...[
                  if (i > 0) const SizedBox(width: 3),
                  Expanded(
                    child: Transform(
                      transform: Matrix4.skewX(-0.26),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(1.5),
                          color: i < activeSegs
                              ? Color.lerp(const Color(0xFF2AD098), const Color(0xFFF8B03E), i / 9.0)
                              : const Color(0xFF202734),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Right Cadillac Wing Pod: MAGI // 指揮部 pending items + M-1 / B-2 / C-3 triad cells.
class EvaMagiWingPod extends StatelessWidget {
  const EvaMagiWingPod({super.key, required this.pending, required this.phase, required this.onTap});

  final int pending;
  final double phase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badge = pending.toString().padLeft(2, '0');
    const cells = [
      ('M-1', Color(0xFFF2A830)),
      ('B-2', Color(0xFFF5862A)),
      ('C-3', Color(0xFFE83026)),
    ];
    return EvaOctagonalFrame(
      chamfer: 9,
      borderColor: const Color(0xFF92302A),
      fillColor: const Color(0xFF0D0E15),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text(
                'MAGI // ',
                style: TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontSize: 8.8,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF9A949E),
                ),
              ),
              Text(
                '指揮部',
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 10.2,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE0B892),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                badge,
                style: const TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                  color: Color(0xFFEC362C),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  pending > 0 ? '項協作待拍板' : '蜂巢協作待命',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFECE8E0),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              for (int i = 0; i < cells.length; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3.5),
                      color: cells[i].$2.withValues(
                        alpha: 0.72 + 0.28 * math.sin(phase * 2 * math.pi + i * 1.4),
                      ),
                    ),
                    child: Text(
                      cells[i].$1,
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 8.2,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0E0C0C),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Live 120Hz Cadillac Super-Cruise 3D Perspective Telemetry Horizon Viewport.
class EvaCadillacHorizonPanel extends StatelessWidget {
  const EvaCadillacHorizonPanel({super.key, required this.phase, required this.connected, required this.onTap});

  final double phase;
  final bool connected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return EvaOctagonalFrame(
      chamfer: 10,
      borderColor: const Color(0xFF424E64),
      fillColor: const Color(0xFF070A10),
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            color: const Color(0xFF0A0E16),
            child: Row(
              children: [
                const Text(
                  'TELEMETRY HORIZON · 120Hz',
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 8.8,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF8E9CB4),
                  ),
                ),
                const Spacer(),
                Container(
                  width: 5.5,
                  height: 5.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? const Color(0xFFF8AC38) : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  connected ? 'SUPER-SYNC' : 'STANDBY',
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 8.8,
                    fontWeight: FontWeight.w700,
                    color: connected ? const Color(0xFFF8B244) : const Color(0xFF8A94A8),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 66,
            child: ClipRect(
              child: CustomPaint(painter: _SuperCruiseHorizonPainter(phase: phase)),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF090D15),
              border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 0.7)),
            ),
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? const Color(0xFF34E09C) : const Color(0xFFF5A623),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    connected
                        ? 'DSH 2.1.0 核心在线 · 实时神经链路稳定 · 120Hz 硬件渲染'
                        : '本机核心待命中 · 点击启动 DSH 2.1.0 与全部作战核心',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.6, color: Color(0xFFD0D8E6)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SuperCruiseHorizonPainter extends CustomPainter {
  const _SuperCruiseHorizonPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final horizonY = h * 0.34;
    final cx = w / 2;

    final amberPath = Path()..moveTo(0, horizonY);
    final icePath = Path();
    for (int i = 0; i <= 48; i++) {
      final u = i / 48.0;
      final x = u * w;
      final env = math.sin(u * math.pi);
      final h1 = (7.5 * math.sin(u * 14.0 - phase * 4 * math.pi) +
              4.5 * math.cos(u * 23.0 + phase * 2 * math.pi) +
              5.0) *
          env;
      final h2 = (5.5 * math.sin(u * 19.0 + phase * 4 * math.pi + 1.1) +
              3.0 * math.sin(u * 31.0 - phase * 2 * math.pi) +
              3.0) *
          env;
      amberPath.lineTo(x, horizonY - math.max(0.8, h1));
      if (i == 0) {
        icePath.moveTo(x, horizonY - math.max(0.4, h2));
      } else {
        icePath.lineTo(x, horizonY - math.max(0.4, h2));
      }
    }
    final fillPath = Path.from(amberPath)
      ..lineTo(w, horizonY)
      ..close();
    canvas.drawPath(fillPath, Paint()..color = const Color(0xFFF5982A).withValues(alpha: 0.16));
    canvas.drawPath(
      icePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF68B8FF).withValues(alpha: 0.55),
    );
    canvas.drawPath(
      amberPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFFFCB64A).withValues(alpha: 0.92),
    );

    // Advancing 3D perspective horizontal distance scanlines (2x smooth road velocity!)
    const rows = 6;
    final roadPhase = (phase * 2.0) % 1.0;
    for (int r = 0; r < rows; r++) {
      final t = ((r + roadPhase) % rows) / rows;
      final depth = t * t;
      final y = horizonY + depth * (h - horizonY);
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..strokeWidth = 0.95
          ..color = Color.lerp(const Color(0xFF8C6838), const Color(0xFFF29836), depth)!
              .withValues(alpha: 0.25 + 0.70 * depth),
      );
    }

    const lanes = [-3.2, -2.0, -1.2, -0.56, 0.0, 0.56, 1.2, 2.0, 3.2];
    for (final lo in lanes) {
      final topX = cx + lo * 14.0;
      final botX = cx + lo * 86.0;
      if (lo.abs() == 0.56) {
        canvas.drawLine(
          Offset(topX, horizonY),
          Offset(botX, h),
          Paint()
            ..color = const Color(0xFF52BAFF).withValues(alpha: 0.48)
            ..strokeWidth = 4.2
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
        canvas.drawLine(
          Offset(topX, horizonY),
          Offset(botX, h),
          Paint()
            ..color = const Color(0xFF8AD4FF)
            ..strokeWidth = 1.5,
        );
      } else if (lo == 0.0) {
        for (int d = 0; d < 4; d++) {
          final td0 = ((d + roadPhase * 2.0) % 4) / 4.0;
          final td1 = math.min(1.0, td0 + 0.16);
          final ya = horizonY + math.pow(td0, 1.8) * (h - horizonY);
          final yb = horizonY + math.pow(td1, 1.8) * (h - horizonY);
          canvas.drawLine(
            Offset(cx, ya),
            Offset(cx, yb),
            Paint()
              ..color = const Color(0xFFFCC65C).withValues(alpha: 0.40 + 0.60 * td0)
              ..strokeWidth = 1.7,
          );
        }
      } else {
        canvas.drawLine(
          Offset(topX, horizonY),
          Offset(botX, h),
          Paint()
            ..color = const Color(0xFFBA7C36).withValues(alpha: 0.40)
            ..strokeWidth = 0.8,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SuperCruiseHorizonPainter old) => old.phase != phase;
}
