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
    final glow = Paint()
      ..shader = RadialGradient(
        center: character == EvaCharacter.asuka
            ? const Alignment(0.75, 0.80)
            : (character == EvaCharacter.nerv ? const Alignment(0.0, -0.75) : const Alignment(-0.65, -0.70)),
        radius: 0.95,
        colors: [
          primary.withValues(alpha: isDark ? 0.16 : 0.11),
          secondary.withValues(alpha: isDark ? 0.08 : 0.05),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, glow);

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = primary.withValues(alpha: isDark ? 0.09 : 0.07);
    if (character == EvaCharacter.asuka) {
      for (var i = 0; i < 4; i++) {
        final offset = i * 24.0;
        canvas.drawLine(
          Offset(size.width * 0.55 + offset, size.height),
          Offset(size.width, size.height * 0.68 + offset),
          line,
        );
      }
    } else if (character == EvaCharacter.nerv) {
      for (double x = 16; x < size.width; x += 63) {
        _drawHex(canvas, Offset(x, 64), 18, line);
      }
    } else {
      canvas.drawCircle(Offset(size.width * 0.85, size.height * 0.16), 62, line);
      canvas.drawCircle(
        Offset(size.width * 0.85, size.height * 0.16),
        92,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..color = secondary.withValues(alpha: isDark ? 0.08 : 0.06),
      );
    }
  }

  void _drawHex(Canvas canvas, Offset center, double r, Paint paint) {
    final path = Path();
    for (var i = 0; i < 6; i++) {
      final a = (60 * i - 30) * math.pi / 180;
      final pt = Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant EvaSceneAtmospherePainter old) =>
      old.character != character || old.isDark != isDark || old.primary != primary || old.secondary != secondary;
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
