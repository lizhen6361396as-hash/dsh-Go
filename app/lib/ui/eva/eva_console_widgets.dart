import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Crisp EVA diagonal caution hazard stripes (`////`) drawn via pure vector CustomPainter.
class EvaHazardStripe extends StatelessWidget {
  const EvaHazardStripe({
    super.key,
    this.width = 40,
    this.height = 10,
    this.color = const Color(0xFFC91E1A),
    this.stripeWidth = 4.2,
    this.gap = 3.8,
  });

  final double width;
  final double height;
  final Color color;
  final double stripeWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _HazardStripePainter(color: color, stripeWidth: stripeWidth, gap: gap),
      ),
    );
  }
}

class _HazardStripePainter extends CustomPainter {
  const _HazardStripePainter({required this.color, required this.stripeWidth, required this.gap});

  final Color color;
  final double stripeWidth;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..color = color;
    final step = stripeWidth + gap;
    final skew = size.height * 0.62;
    for (double x = -skew; x < size.width + step; x += step) {
      final path = Path()
        ..moveTo(x + skew, 0)
        ..lineTo(x + skew + stripeWidth, 0)
        ..lineTo(x + stripeWidth, size.height)
        ..lineTo(x, size.height)
        ..close();
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HazardStripePainter old) =>
      old.color != color || old.stripeWidth != stripeWidth || old.gap != gap;
}

/// Authentic NERV octagonal chamfered tactical console frame (0 FPS idle, optional CRT glow).
class EvaOctagonalFrame extends StatelessWidget {
  const EvaOctagonalFrame({
    super.key,
    required this.child,
    this.chamfer = 10.0,
    this.borderColor = const Color(0xFFF5A623),
    this.fillColor = const Color(0xFF10131B),
    this.padding = const EdgeInsets.all(12),
    this.glow = false,
    this.onTap,
  });

  final Widget child;
  final double chamfer;
  final Color borderColor;
  final Color fillColor;
  final EdgeInsetsGeometry padding;
  final bool glow;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final inner = CustomPaint(
      painter: _OctagonFramePainter(
        chamfer: chamfer,
        borderColor: borderColor,
        fillColor: fillColor,
        glow: glow,
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return inner;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(chamfer),
        child: inner,
      ),
    );
  }
}

class _OctagonFramePainter extends CustomPainter {
  const _OctagonFramePainter({
    required this.chamfer,
    required this.borderColor,
    required this.fillColor,
    this.glow = false,
  });

  final double chamfer;
  final Color borderColor;
  final Color fillColor;
  final bool glow;

  Path _octPath(Size size, double inset) {
    final c = chamfer;
    final l = inset;
    final t = inset;
    final r = size.width - inset;
    final b = size.height - inset;
    return Path()
      ..moveTo(l + c, t)
      ..lineTo(r - c, t)
      ..lineTo(r, t + c)
      ..lineTo(r, b - c)
      ..lineTo(r - c, b)
      ..lineTo(l + c, b)
      ..lineTo(l, b - c)
      ..lineTo(l, t + c)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final fillPath = _octPath(size, 0.5);
    canvas.drawPath(fillPath, Paint()..color = fillColor);
    if (glow) {
      final rect = Offset.zero & size;
      canvas.save();
      canvas.clipPath(fillPath);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              borderColor.withValues(alpha: 0.14),
              const Color(0xFFE22B23).withValues(alpha: 0.08),
              Colors.transparent,
            ],
          ).createShader(rect),
      );
      canvas.restore();
      canvas.drawPath(
        fillPath,
        Paint()
          ..color = borderColor.withValues(alpha: 0.18)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5,
      );
    }
    canvas.drawPath(
      fillPath,
      Paint()
        ..color = borderColor.withValues(alpha: glow ? 0.72 : 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = glow ? 1.2 : 1.0,
    );

    // Bright NERV corner accents on chamfer bevels
    final c = chamfer;
    final w = size.width;
    final h = size.height;
    final accent = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.square;
    final len = 10.0;
    // Top-left & bottom-right highlights
    canvas.drawPath(
      Path()
        ..moveTo(0.8, c + len)
        ..lineTo(0.8, c)
        ..lineTo(c, 0.8)
        ..lineTo(c + len, 0.8)
        ..moveTo(w - c - len, h - 0.8)
        ..lineTo(w - c, h - 0.8)
        ..lineTo(w - 0.8, h - c)
        ..lineTo(w - 0.8, h - c - len),
      accent,
    );
  }

  @override
  bool shouldRepaint(covariant _OctagonFramePainter old) =>
      old.chamfer != chamfer || old.borderColor != borderColor || old.fillColor != fillColor || old.glow != glow;
}

/// Crisp hexagonal top-bar icon button matching NERV Command Console design.
class EvaHexIconButton extends StatelessWidget {
  const EvaHexIconButton({
    super.key,
    required this.icon,
    required this.color,
    required this.borderColor,
    required this.onTap,
    this.fillColor = Colors.transparent,
    this.size = 34,
    this.tooltip,
  });

  final IconData icon;
  final Color color;
  final Color borderColor;
  final Color fillColor;
  final VoidCallback onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _HexButtonPainter(borderColor: borderColor, fillColor: fillColor),
          child: Center(child: Icon(icon, size: size * 0.48, color: color)),
        ),
      ),
    );
    return tooltip == null ? child : Tooltip(message: tooltip!, child: child);
  }
}

class _HexButtonPainter extends CustomPainter {
  const _HexButtonPainter({required this.borderColor, required this.fillColor});

  final Color borderColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy) - 1.0;
    final path = Path();
    for (int i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      final pt = Offset(cx + r * math.cos(angle), cy + r * math.sin(angle));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    if (fillColor != Colors.transparent) {
      canvas.drawPath(path, Paint()..color = fillColor);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15,
    );
  }

  @override
  bool shouldRepaint(covariant _HexButtonPainter old) =>
      old.borderColor != borderColor || old.fillColor != fillColor;
}

/// Widget 1: Authentic EVA MAGI 3D Wireframe Terrain & Sync Harmonic Monitor (0 FPS idle).
class EvaWireframeTerrainMonitor extends StatelessWidget {
  const EvaWireframeTerrainMonitor({
    super.key,
    required this.syncLabel,
    required this.online,
    this.height = 84,
    this.onTap,
  });

  final String syncLabel;
  final bool online;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final amber = online ? const Color(0xFFF5A623) : const Color(0xFFE22B23);
    return EvaOctagonalFrame(
      borderColor: amber,
      fillColor: const Color(0xFF0E1118).withValues(alpha: 0.88),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: amber, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  syncLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: amber,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                online ? 'ONLINE' : 'STANDBY',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: amber.withValues(alpha: 0.78),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: height,
            width: double.infinity,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _WireframeTerrainPainter(amber: amber, crimson: const Color(0xFFE22B23)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WireframeTerrainPainter extends CustomPainter {
  const _WireframeTerrainPainter({required this.amber, required this.crimson});

  final Color amber;
  final Color crimson;

  double _elevation(double nx, double nz) {
    final p1 = math.exp(-((nx - 0.34) * (nx - 0.34) * 20 + (nz - 0.45) * (nz - 0.45) * 14)) * 0.92;
    final p2 = math.exp(-((nx - 0.72) * (nx - 0.72) * 24 + (nz - 0.55) * (nz - 0.55) * 18)) * 0.68;
    final p3 = math.exp(-((nx - 0.16) * (nx - 0.16) * 28 + (nz - 0.60) * (nz - 0.60) * 20)) * 0.45;
    return (p1 + p2 + p3).clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Ambient radial heat glow behind peaks
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.22, 0.25),
          radius: 0.85,
          colors: [
            amber.withValues(alpha: 0.16),
            crimson.withValues(alpha: 0.08),
            Colors.transparent,
          ],
        ).createShader(rect),
    );

    const rows = 9;
    const cols = 22;
    final grid = List.generate(rows, (r) {
      final nz = r / (rows - 1);
      final baseY = size.height * (0.36 + nz * 0.60);
      final persp = 0.84 + nz * 0.16;
      final padX = size.width * (1.0 - persp) * 0.5;
      return List.generate(cols, (c) {
        final nx = c / (cols - 1);
        final h = _elevation(nx, nz) * size.height * 0.48 * (0.55 + nz * 0.45);
        return Offset(padX + nx * size.width * persp, baseY - h);
      });
    });

    // Horizontal ridge lines
    for (int r = 0; r < rows; r++) {
      final nz = r / (rows - 1);
      final linePaint = Paint()
        ..color = Color.lerp(crimson, amber, nz)!.withValues(alpha: 0.28 + nz * 0.52)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7 + nz * 0.45;
      final path = Path()..moveTo(grid[r][0].dx, grid[r][0].dy);
      for (int c = 1; c < cols; c++) {
        path.lineTo(grid[r][c].dx, grid[r][c].dy);
      }
      canvas.drawPath(path, linePaint);
    }

    // Vertical cross-section ribs
    final ribPaint = Paint()
      ..color = amber.withValues(alpha: 0.26)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    for (int c = 0; c < cols; c += 2) {
      final path = Path()..moveTo(grid[0][c].dx, grid[0][c].dy);
      for (int r = 1; r < rows; r++) {
        path.lineTo(grid[r][c].dx, grid[r][c].dy);
      }
      canvas.drawPath(path, ribPaint);
    }

    // Crisp corner view-finder brackets
    final corner = Paint()
      ..color = amber.withValues(alpha: 0.62)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    const b = 8.0;
    canvas.drawPath(
      Path()
        ..moveTo(0, b)
        ..lineTo(0, 0)
        ..lineTo(b, 0)
        ..moveTo(size.width - b, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, b)
        ..moveTo(0, size.height - b)
        ..lineTo(0, size.height)
        ..lineTo(b, size.height)
        ..moveTo(size.width - b, size.height)
        ..lineTo(size.width, size.height)
        ..lineTo(size.width, size.height - b),
      corner,
    );
  }

  @override
  bool shouldRepaint(covariant _WireframeTerrainPainter old) => old.amber != amber || old.crimson != crimson;
}

/// Widget 2: Authentic EVA Slanted Segmented Energy / Concurrency Bar (Glowing CRT Amber -> Vermilion).
class EvaSlantedEnergyBar extends StatelessWidget {
  const EvaSlantedEnergyBar({
    super.key,
    required this.fraction,
    this.segments = 10,
    this.height = 24,
    this.pulsePhase = -1.0,
  });

  final double fraction;
  final int segments;
  final double height;
  final double pulsePhase;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SlantedEnergyPainter(
            fraction: fraction.clamp(0.0, 1.0),
            segments: segments,
            pulsePhase: pulsePhase,
          ),
        ),
      ),
    );
  }
}

class _SlantedEnergyPainter extends CustomPainter {
  const _SlantedEnergyPainter({required this.fraction, required this.segments, required this.pulsePhase});

  final double fraction;
  final int segments;
  final double pulsePhase;

  @override
  void paint(Canvas canvas, Size size) {
    final skew = size.height * 0.34;
    const gap = 4.5;
    final usableW = size.width - skew - gap * (segments - 1);
    final segW = math.max(4.0, usableW / segments);
    final activeCount = (fraction * segments).ceil().clamp(0, segments);

    for (int i = 0; i < segments; i++) {
      final t = segments <= 1 ? 0.0 : i / (segments - 1);
      final left = i * (segW + gap);
      final path = Path()
        ..moveTo(left + skew, 0)
        ..lineTo(left + skew + segW, 0)
        ..lineTo(left + segW, size.height)
        ..lineTo(left, size.height)
        ..close();

      final color = Color.lerp(const Color(0xFFFFD84D), const Color(0xFFE22B23), t)!;
      final active = i < activeCount;
      if (active) {
        // Authentic CRT phosphor outer bloom behind each active bar
        canvas.drawPath(
          path,
          Paint()
            ..color = color.withValues(alpha: 0.28)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.2,
        );
        final segRect = Rect.fromLTWH(left, 0, segW + skew, size.height);
        final shimmerBoost = pulsePhase >= 0
            ? (1.0 - ((t - pulsePhase).abs() * 4.5).clamp(0.0, 1.0)) * 0.24
            : 0.0;
        canvas.drawPath(
          path,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(color, Colors.white, 0.28 + shimmerBoost)!,
                color,
                Color.lerp(color, const Color(0xFF6B0F0B), 0.22)!,
              ],
            ).createShader(segRect),
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.34 + shimmerBoost)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8,
        );
      } else {
        canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.16));
        canvas.drawPath(
          path,
          Paint()
            ..color = color.withValues(alpha: 0.26)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.7,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SlantedEnergyPainter old) =>
      old.fraction != fraction || old.segments != segments || old.pulsePhase != pulsePhase;
}

/// Widget 3: Authentic MAGI Interlocking 3-Hexagon Status Block + 3 Signal Bars.
class EvaMagiTriadHexWidget extends StatelessWidget {
  const EvaMagiTriadHexWidget({
    super.key,
    required this.activeNodes,
    required this.pendingCount,
    this.height = 56,
  });

  final int activeNodes;
  final int pendingCount;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _MagiTriadPainter(activeNodes: activeNodes, pendingCount: pendingCount),
        ),
      ),
    );
  }
}

class _MagiTriadPainter extends CustomPainter {
  const _MagiTriadPainter({required this.activeNodes, required this.pendingCount});

  final int activeNodes;
  final int pendingCount;

  void _drawFlatHex(Canvas canvas, Offset center, double r, Color fill, Color stroke) {
    final path = Path();
    for (int i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      final pt = Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a));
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
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.height * 0.34, 20.0);
    final cy = size.height * 0.52;
    final startX = r + 6;
    const amber = Color(0xFFF5A623);
    const orange = Color(0xFFE86A1E);
    const crimson = Color(0xFFE22B23);

    // 3 interlocking MAGI hexagons (MELCHIOR / BALTHASAR / CASPER)
    _drawFlatHex(
      canvas,
      Offset(startX, cy),
      r,
      amber.withValues(alpha: 0.78),
      const Color(0xFFFFD166),
    );
    _drawFlatHex(
      canvas,
      Offset(startX + r * 1.62, cy - r * 0.56),
      r * 0.86,
      orange.withValues(alpha: activeNodes > 0 ? 0.78 : 0.32),
      amber,
    );
    _drawFlatHex(
      canvas,
      Offset(startX + r * 1.62, cy + r * 0.56),
      r * 0.86,
      crimson.withValues(alpha: pendingCount > 0 ? 0.86 : 0.42),
      const Color(0xFFFF6B5E),
    );
    _drawFlatHex(
      canvas,
      Offset(startX + r * 3.16, cy),
      r,
      crimson.withValues(alpha: pendingCount > 0 ? 0.88 : 0.54),
      amber,
    );

    // Right-side 3 telemetry bars
    final barLeft = startX + r * 4.65;
    final barMaxW = math.max(24.0, size.width - barLeft - 4);
    final ratios = [0.92, pendingCount > 0 ? 0.84 : 0.56, activeNodes > 0 ? 0.72 : 0.34];
    final colors = [amber, orange, crimson];
    for (int i = 0; i < 3; i++) {
      final y = size.height * (0.20 + i * 0.28);
      final track = Rect.fromLTWH(barLeft, y, barMaxW, 4.5);
      canvas.drawRect(track, Paint()..color = Colors.white.withValues(alpha: 0.08));
      canvas.drawRect(
        Rect.fromLTWH(barLeft, y, barMaxW * ratios[i], 4.5),
        Paint()..color = colors[i],
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MagiTriadPainter old) =>
      old.activeNodes != activeNodes || old.pendingCount != pendingCount;
}
