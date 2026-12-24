import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';

/// Atmospheric light-veil & understated geometric accent painter for EVA scenes.
class EvaSceneAtmospherePainter extends CustomPainter {
  const EvaSceneAtmospherePainter({
    required this.character,
    required this.isDark,
    required this.primary,
    required this.secondary,
  });

  final EvaCharacter character;
  final bool isDark;
  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    // Whisper-light atmospheric bloom only; risograph wallpapers already carry
    // authentic hand-drafted radar rings & crosshairs.
    final glow = Paint()
      ..shader = RadialGradient(
        center: character == EvaCharacter.asuka
            ? const Alignment(0.70, 0.82)
            : (character == EvaCharacter.nerv ? const Alignment(0.0, -0.78) : const Alignment(-0.65, -0.72)),
        radius: 0.90,
        colors: [
          primary.withValues(alpha: isDark ? 0.09 : 0.05),
          secondary.withValues(alpha: isDark ? 0.04 : 0.025),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, glow);
  }

  @override
  bool shouldRepaint(covariant EvaSceneAtmospherePainter old) =>
      old.character != character || old.isDark != isDark || old.primary != primary || old.secondary != secondary;
}

/// Rich 120Hz cinematic sunlit-ocean & NERV precision kinetic overlay for White Gallery Home:
/// 1) Swaying warm volumetric sunbeams (God-rays) from upper-right sky
/// 2) Dual counter-rotating bronze-gold NERV compass arcs + orbiting marker dots
/// 3) Shimmering animated ocean wave glints along the lower shoreline
/// 4) 20 multi-depth drifting luminous dust motes & soft bokeh orbs
class EvaLightHeroKineticPainter extends CustomPainter {
  const EvaLightHeroKineticPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final t = phase * 2 * math.pi;

    // 1) Swaying warm diagonal sunbeams (God-rays from upper-right sky, clear of faces)
    canvas.save();
    for (int i = 0; i < 3; i++) {
      final sway = math.sin(t + i * 2.05) * 0.055;
      final pulse = 0.5 + 0.5 * math.sin(t * 1.0 + i * 1.7);
      final topX = w * (0.64 + i * 0.16 + sway);
      final botX = w * (0.14 + i * 0.24 + sway * 1.4);
      final beamW = w * (0.16 + i * 0.03);
      final rayPath = Path()
        ..moveTo(topX, 0)
        ..lineTo(topX + beamW * 0.65, 0)
        ..lineTo(botX + beamW * 1.35, h)
        ..lineTo(botX, h)
        ..close();
      final rayPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            const Color(0xFFFFF2C6).withValues(alpha: 0.19 + 0.09 * pulse),
            const Color(0xFFFFD88A).withValues(alpha: 0.08 + 0.04 * pulse),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Offset.zero & size);
      canvas.drawPath(rayPath, rayPaint);
    }
    canvas.restore();

    // 2) Dual counter-rotating NERV precision bronze-gold compass arcs + orbiting vernier dots
    final cx = w * 0.50;
    final cy = h * 0.43;
    final rOuter = math.min(w, h) * 0.43;
    final rInner = rOuter - 12.0;

    final outerArc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFFD68D20).withValues(alpha: 0.36);
    for (int k = 0; k < 4; k++) {
      final start = t + k * (math.pi / 2);
      canvas.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: rOuter), start, 0.62, false, outerArc);
      final tipX = cx + rOuter * math.cos(start + 0.62);
      final tipY = cy + rOuter * math.sin(start + 0.62);
      canvas.drawCircle(
        Offset(tipX, tipY),
        2.2,
        Paint()..color = const Color(0xFFFFF3C9).withValues(alpha: 0.72),
      );
    }

    final innerTick = Paint()
      ..strokeWidth = 1.0
      ..color = const Color(0xFFC27216).withValues(alpha: 0.28);
    for (int i = 0; i < 36; i++) {
      final a = -t * 0.5 + (i / 36.0) * 2 * math.pi;
      final major = i % 3 == 0;
      final r0 = major ? rInner - 5.5 : rInner - 2.2;
      canvas.drawLine(
        Offset(cx + r0 * math.cos(a), cy + r0 * math.sin(a)),
        Offset(cx + rInner * math.cos(a), cy + rInner * math.sin(a)),
        innerTick,
      );
    }

    // 3) Animated sunlit ocean glints along the lower shoreline band
    for (int i = 0; i < 16; i++) {
      final row = i % 3;
      final baseY = h * (0.86 + row * 0.042);
      final baseX = ((i * 0.073 + phase * (0.06 + row * 0.02)) % 1.0) * w;
      final twinkle = 0.5 + 0.5 * math.sin(t * 2.0 + i * 1.4);
      final segW = 14.0 + 18.0 * twinkle;
      final alpha = (0.20 + 0.45 * twinkle) * (1.0 - row * 0.16);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(baseX, baseY), width: segW, height: 2.0),
          const Radius.circular(2),
        ),
        Paint()..color = const Color(0xFFFFF8DF).withValues(alpha: alpha.clamp(0.0, 0.75)),
      );
    }

    // 4) 20 multi-depth floating golden dust motes & soft bokeh orbs
    for (int i = 0; i < 20; i++) {
      final seedX = ((i * 0.173 + 0.05) % 0.92) + 0.04;
      final seedY = (i * 0.217 + 0.08) % 1.0;
      final speed = i % 3 == 0 ? 1.0 : (i % 3 == 1 ? 0.65 : 1.35);
      final yFrac = (seedY - phase * speed + 2.0) % 1.0;
      final driftX = math.sin(t * speed + i * 1.35) * (9.0 + (i % 4) * 3.0);
      final env = math.sin(yFrac * math.pi);
      if (env <= 0.05) continue;
      final px = seedX * w + driftX;
      final py = yFrac * h;
      final isBokeh = i % 5 == 0;
      if (isBokeh) {
        final rad = 5.5 + (i % 3) * 2.5;
        canvas.drawCircle(
          Offset(px, py),
          rad,
          Paint()
            ..shader = RadialGradient(
              colors: [
                const Color(0xFFFFF7D9).withValues(alpha: 0.42 * env),
                const Color(0xFFFFD178).withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromCircle(center: Offset(px, py), radius: rad)),
        );
      } else {
        final rad = 1.6 + (i % 3) * 0.8;
        canvas.drawCircle(
          Offset(px, py),
          rad,
          Paint()..color = const Color(0xFFFFF8E2).withValues(alpha: (0.68 * env).clamp(0.0, 0.85)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant EvaLightHeroKineticPainter old) => old.phase != phase;
}

/// Animated live neural sync wave + gliding champagne-gold sheen across the vermilion `01` keycap.
class EvaVermilionWaveSheenPainter extends CustomPainter {
  const EvaVermilionWaveSheenPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1) Crisp live neural sync wave along the bottom third of the vermilion plate
    final wavePath = Path();
    final baseY = h * 0.78;
    const steps = 48;
    for (int i = 0; i <= steps; i++) {
      final frac = i / steps;
      final x = frac * w;
      final env = math.sin(frac * math.pi);
      final y =
          baseY +
          math.sin(frac * 12.0 - phase * 2 * math.pi * 2.0) * 5.2 * env +
          math.sin(frac * 27.0 + phase * 2 * math.pi * 3.0) * 2.1 * env;
      if (i == 0) {
        wavePath.moveTo(x, y);
      } else {
        wavePath.lineTo(x, y);
      }
    }
    canvas.drawPath(
      wavePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..color = const Color(0xFFFFE6B8).withValues(alpha: 0.28),
    );

    // 2) Gliding diagonal satin-gold sheen
    final sweep = (phase * 1.35) % 1.0;
    final x = -w * 0.35 + sweep * (w * 1.7);
    final rect = Rect.fromLTWH(x - 75, 0, 150, h);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.transparent,
          const Color(0xFFFFE9BD).withValues(alpha: 0.18),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant EvaVermilionWaveSheenPainter old) => old.phase != phase;
}

/// Crisp L-shaped NERV tactical corner brackets painted on hardware keycaps.
class EvaKeycapCornerPainter extends CustomPainter {
  const EvaKeycapCornerPainter({required this.color, this.length = 8.0, this.strokeWidth = 1.4});

  final Color color;
  final double length;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.square;
    final w = size.width;
    final h = size.height;
    const pad = 4.5;
    // Top-left bracket
    canvas.drawLine(Offset(pad, pad + length), const Offset(pad, pad), p);
    canvas.drawLine(const Offset(pad, pad), Offset(pad + length, pad), p);
    // Bottom-right bracket
    canvas.drawLine(Offset(w - pad - length, h - pad), Offset(w - pad, h - pad), p);
    canvas.drawLine(Offset(w - pad, h - pad), Offset(w - pad, h - pad - length), p);
  }

  @override
  bool shouldRepaint(covariant EvaKeycapCornerPainter old) =>
      old.color != color || old.length != length || old.strokeWidth != strokeWidth;
}

/// Vector fallback emblem rendered only if bundled/custom portrait images fail to decode.
class EvaEmblemPainter extends CustomPainter {
  const EvaEmblemPainter({required this.character, required this.color, required this.secondaryColor});

  final EvaCharacter character;
  final Color color;
  final Color secondaryColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (character == EvaCharacter.asuka) {
      final left = Path()
        ..moveTo(cx - size.width * 0.34, cy - size.height * 0.05)
        ..lineTo(cx - size.width * 0.14, cy - size.height * 0.28)
        ..lineTo(cx - size.width * 0.06, cy + size.height * 0.08)
        ..close();
      final right = Path()
        ..moveTo(cx + size.width * 0.34, cy - size.height * 0.05)
        ..lineTo(cx + size.width * 0.14, cy - size.height * 0.28)
        ..lineTo(cx + size.width * 0.06, cy + size.height * 0.08)
        ..close();
      canvas.drawPath(left, p);
      canvas.drawPath(right, p);
    } else if (character == EvaCharacter.nerv) {
      final tri = Path()
        ..moveTo(cx, cy - size.height * 0.32)
        ..lineTo(cx + size.width * 0.30, cy + size.height * 0.24)
        ..lineTo(cx - size.width * 0.30, cy + size.height * 0.24)
        ..close();
      canvas.drawPath(tri, p);
      canvas.drawCircle(Offset(cx, cy + size.height * 0.05), size.width * 0.09, Paint()..color = secondaryColor);
    } else {
      canvas.drawCircle(Offset(cx, cy), size.width * 0.28, p);
      canvas.drawCircle(Offset(cx, cy), size.width * 0.08, Paint()..color = secondaryColor);
    }
  }

  @override
  bool shouldRepaint(covariant EvaEmblemPainter old) =>
      old.character != character || old.color != color || old.secondaryColor != secondaryColor;
}
