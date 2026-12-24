import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../launch/launch_state.dart';
import 'eva_console_widgets.dart';

/// Snappy, zero-DSH-Go cold launch screen for the EVA Agent standalone build.
/// Matches `NERV ARCHIVE` (`#F6F5F0` light) & `NERV COMMAND` (`#0B0D12` dark) palettes,
/// displays Unit-02 launcher icon + NERV hazard stripe + clean EVA AGENT wordmark,
/// completes in under 1 second, and yields immediately on tap.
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
    final bg = dark ? const Color(0xFF090B0F) : const Color(0xFFF1EEE5);
    final ink = dark ? const Color(0xFFF4F5F7) : const Color(0xFF14161D);
    final muted = dark ? const Color(0xFF8C94A4) : const Color(0xFF6B6A64);
    final accent = dark ? const Color(0xFFE22B23) : const Color(0xFFC61712);

    return ColoredBox(
      color: bg,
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
                        width: 92,
                        height: 92,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dark ? const Color(0xFF13161E) : Colors.white,
                          border: Border.all(color: accent.withValues(alpha: dark ? 0.65 : 0.45), width: 1.5),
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
                                  errorBuilder: (_, _, _) => Center(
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
                              fontFamily: 'EvaMatisse',
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 4.0,
                              color: ink,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              EvaHazardStripe(width: 24, height: 8, color: accent),
                              const SizedBox(width: 8),
                              Text(
                                dark ? 'NERV // COMMAND' : 'NERV // ARCHIVE',
                                style: TextStyle(
                                  fontFamily: 'EvaMatisse',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.6,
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
    final ringColor = dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFF121419).withValues(alpha: 0.06);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = ringColor;

    for (final r in [76.0, 118.0, 168.0]) {
      canvas.drawCircle(center, r * (0.94 + 0.06 * progress), ringPaint);
    }

    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.square
      ..color = accent.withValues(alpha: (0.72 * progress).clamp(0.0, 0.72));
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
