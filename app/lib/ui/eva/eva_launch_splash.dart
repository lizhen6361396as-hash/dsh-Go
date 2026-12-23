import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../launch/launch_state.dart';

/// Snappy, zero-DSH-Go cold launch screen for the EVA Agent standalone build.
/// Displays EVA Agent's archival light / midnight obsidian canvas, delicate concentric
/// technical sync rings, the active EVA Unit-02 emblem, and clean EVA AGENT wordmark.
/// Completes in under 1 second and yields immediately on tap.
class EvaLaunchSplash extends StatelessWidget {
  const EvaLaunchSplash({
    super.key,
    required this.snapshot,
    required this.progress,
    this.reduced = false,
  });

  final LaunchSnapshot snapshot;
  final Animation<double> progress;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final dark = snapshot.dark;
    final bgTop = dark ? const Color(0xFF0B101D) : const Color(0xFFF8F6F1);
    final bgBottom = dark ? const Color(0xFF080C17) : const Color(0xFFF2EDE4);
    final ink = dark ? const Color(0xFFF3F5FA) : const Color(0xFF151821);
    final muted = dark ? const Color(0xFF8C9AB4) : const Color(0xFF6B7280);
    const accent = Color(0xFFD94230);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [bgTop, bgBottom],
        ),
      ),
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final t = reduced ? 1.0 : Curves.easeOutCubic.transform(progress.value.clamp(0.0, 1.0));
          final textOpacity = reduced ? 1.0 : ((t - 0.12) / 0.55).clamp(0.0, 1.0);
          final scale = reduced ? 1.0 : (0.94 + 0.06 * t);
          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _EvaSyncRingPainter(progress: t, dark: dark, accent: accent),
              ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Transform.scale(
                      scale: scale,
                      child: Container(
                        width: 94,
                        height: 94,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dark ? const Color(0xFF131B2E) : Colors.white,
                          border: Border.all(color: accent.withValues(alpha: dark ? 0.55 : 0.42), width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: dark ? 0.22 : 0.14),
                              blurRadius: 28,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.all(5),
                        child: ClipOval(
                          child: snapshot.icon != null
                              ? RawImage(image: snapshot.icon, fit: BoxFit.cover)
                              : Image.asset(
                                  'assets/eva/asuka-avatar.jpg',
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  cacheWidth: 256,
                                  errorBuilder: (_, _, _) => const Center(
                                    child: Icon(Icons.hexagon_outlined, size: 42, color: accent),
                                  ),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Opacity(
                      opacity: textOpacity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'EVA AGENT',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 4.5,
                              color: ink,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(color: accent, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                'UNIT-02 · SYNC INITIALIZING',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.8,
                                  color: muted,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EvaSyncRingPainter extends CustomPainter {
  const _EvaSyncRingPainter({required this.progress, required this.dark, required this.accent});

  final double progress;
  final bool dark;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 - 22);
    final ringColor = dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFF151821).withValues(alpha: 0.06);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = ringColor;

    for (final r in [76.0, 118.0, 168.0]) {
      canvas.drawCircle(center, r * (0.94 + 0.06 * progress), ringPaint);
    }

    // Fine rotating vermilion calibration arc
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = accent.withValues(alpha: (0.65 * progress).clamp(0.0, 0.7));
    final sweep = math.pi * 0.45 * progress;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 76.0),
      -math.pi / 2 + progress * math.pi * 0.65,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _EvaSyncRingPainter old) =>
      old.progress != progress || old.dark != dark || old.accent != accent;
}
