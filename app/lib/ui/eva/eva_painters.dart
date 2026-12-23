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
