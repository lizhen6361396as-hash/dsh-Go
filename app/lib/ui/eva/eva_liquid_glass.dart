import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import 'eva_theme.dart';

/// Rebuild-EVA Apple iOS 26 style Liquid Glass surface with translucent fill + 45° specular rim light.
/// Uses GPU-cheap gradient layering by default (zero BackdropFilter offscreen re-blur flicker
/// during 120Hz scrolling/streaming); set [useBackdropBlur] only for static overlays.
class EvaLiquidGlass extends StatelessWidget {
  const EvaLiquidGlass({
    super.key,
    required this.child,
    required this.isDark,
    this.tint,
    this.blur = 24,
    this.useBackdropBlur = false,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.padding,
    this.boxShadow,
  });

  final Widget child;
  final bool isDark;
  final Color? tint;
  final double blur;
  final bool useBackdropBlur;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final List<BoxShadow>? boxShadow;

  @override
  Widget build(BuildContext context) {
    final baseColor = tint ??
        (isDark
            ? const Color(0xFF0E1728).withValues(alpha: useBackdropBlur ? 0.78 : 0.88)
            : const Color(0xFFFFFFFF).withValues(alpha: useBackdropBlur ? 0.82 : 0.92));

    final inner = CustomPaint(
      foregroundPainter: _EvaSpecularRimPainter(
        borderRadius: borderRadius,
        isDark: isDark,
        strokeWidth: 0.85,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color: baseColor,
        ),
        child: child,
      ),
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadow ??
            [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.30)
                    : const Color(0xFF0F172A).withValues(alpha: 0.11),
                blurRadius: 18,
                offset: const Offset(0, 5),
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: useBackdropBlur
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: inner,
              )
            : inner,
      ),
    );
  }
}

/// GPU-cheap specular liquid-glass bubble for 120Hz scrolling chat timelines (NO BackdropFilter).
class EvaLiquidBubble extends StatelessWidget {
  const EvaLiquidBubble({
    super.key,
    required this.child,
    required this.isDark,
    this.opacity = 0.86,
    this.tint,
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
  });

  final Widget child;
  final bool isDark;
  final double opacity;
  final Color? tint;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final alpha = opacity.clamp(0.65, 0.96);
    final base = tint ?? (isDark ? const Color(0xFF131F34) : const Color(0xFFFFFFFF));
    final fillColor = base.withValues(alpha: isDark ? alpha : alpha.clamp(0.72, 0.98));

    return CustomPaint(
      foregroundPainter: _EvaSpecularRimPainter(
        borderRadius: borderRadius,
        isDark: isDark,
        strokeWidth: 0.80,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color: fillColor,
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.22)
                  : const Color(0xFF0F172A).withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

class _EvaSpecularRimPainter extends CustomPainter {
  const _EvaSpecularRimPainter({
    required this.borderRadius,
    required this.isDark,
    this.strokeWidth = 0.85,
  });

  final BorderRadius borderRadius;
  final bool isDark;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect).deflate(strokeWidth / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.09),
                Colors.white.withValues(alpha: 0.05),
              ]
            : [
                const Color(0xFF0F172A).withValues(alpha: 0.14),
                const Color(0xFF0F172A).withValues(alpha: 0.09),
                const Color(0xFF0F172A).withValues(alpha: 0.12),
              ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _EvaSpecularRimPainter old) =>
      old.isDark != isDark || old.borderRadius != borderRadius || old.strokeWidth != strokeWidth;
}

/// Official colored brand icon badge for each AI model/backend (bundled PNG assets).
class EvaModelBrandIcon extends StatelessWidget {
  const EvaModelBrandIcon({
    super.key,
    required this.kind,
    this.size = 24,
    this.showBg = true,
    this.isDark = true,
  });

  final String kind;
  final double size;
  final bool showBg;
  final bool isDark;

  static String? assetForKind(String raw, {required bool isDark}) {
    final k = raw.toLowerCase();
    if (k.contains('antigravity') || k.contains('acp:agy') || k == 'agy') {
      return 'assets/eva/icons/antigravity.png';
    }
    if (k.contains('gemini')) return 'assets/eva/icons/gemini.png';
    if (k.contains('claude') || k.contains('anthropic')) return 'assets/eva/icons/claude.png';
    if (k.contains('deepseek') || k == 'dsh') return 'assets/eva/icons/deepseek.png';
    if (k.contains('codex') || k.contains('openai') || k.contains('gpt') || k.contains('o3') || k.contains('o4')) {
      return isDark ? 'assets/eva/icons/openai_dark.png' : 'assets/eva/icons/openai.png';
    }
    if (k.contains('opencode')) {
      return isDark ? 'assets/eva/icons/opencode_dark.png' : 'assets/eva/icons/opencode.png';
    }
    if (k.contains('qwen')) return 'assets/eva/icons/qwen.png';
    if (k.contains('ollama')) {
      return isDark ? 'assets/eva/icons/ollama_dark.png' : 'assets/eva/icons/ollama.png';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final asset = assetForKind(kind, isDark: isDark);
    final iconSize = showBg ? size * 0.68 : size * 0.86;
    final bgColor = showBg
        ? (isDark ? const Color(0xFF202738) : const Color(0xFFF1F5FB))
        : Colors.transparent;

    Widget inner;
    if (asset != null) {
      inner = Image.asset(
        asset,
        width: iconSize,
        height: iconSize,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(
          Icons.auto_awesome_rounded,
          size: iconSize,
          color: isDark ? const Color(0xFF8AA8F8) : const Color(0xFF3B82F6),
        ),
      );
    } else if (kind.toLowerCase() == 'you' || kind.toLowerCase() == 'user') {
      inner = Icon(
        Icons.person_outline_rounded,
        size: iconSize,
        color: isDark ? const Color(0xFFB9C6DA) : const Color(0xFF475569),
      );
    } else {
      inner = Icon(
        Icons.auto_awesome_rounded,
        size: iconSize,
        color: isDark ? const Color(0xFF8AA8F8) : const Color(0xFF3B82F6),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: showBg
          ? BoxDecoration(
              color: bgColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : const Color(0xFF0F172A).withValues(alpha: 0.08),
                width: 0.75,
              ),
            )
          : null,
      child: Center(child: inner),
    );
  }
}

/// Compact EVA mecha code badge (UNIT-02 / UNIT-00 / MAGI).
class EvaCodeBadge extends StatelessWidget {
  const EvaCodeBadge({super.key, required this.tokens});

  final EvaThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.44 : 0.30),
          width: 0.85,
        ),
      ),
      child: Text(
        tokens.codeBadge,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.7,
          color: tokens.accentPrimary,
        ),
      ),
    );
  }
}

/// Clean circular touch-target icon button.
class EvaCleanIconBtn extends StatelessWidget {
  const EvaCleanIconBtn({
    super.key,
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 22,
    this.tooltip,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      type: MaterialType.transparency,
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: SizedBox(
          width: 38,
          height: 38,
          child: Center(child: Icon(icon, size: size, color: color)),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// Gentle animated wave dots for loading / thinking states.
class EvaWaveTypingDots extends StatefulWidget {
  const EvaWaveTypingDots({super.key, required this.color});

  final Color color;

  @override
  State<EvaWaveTypingDots> createState() => _EvaWaveTypingDotsState();
}

class _EvaWaveTypingDotsState extends State<EvaWaveTypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final t = (_ctrl.value * 2 * math.pi) - i * 0.75;
          final dy = -math.sin(t).clamp(0.0, 1.0) * 4.0;
          final alpha = 0.42 + 0.58 * math.sin(t).clamp(0.0, 1.0);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2.2),
            child: Transform.translate(
              offset: Offset(0, dy),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: alpha),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Precision Rebuild-EVA circular context ring (green < 60%, amber 60–80%, crimson >= 80%).
class EvaContextUsageRing extends StatelessWidget {
  const EvaContextUsageRing({
    super.key,
    required this.fraction,
    required this.tokens,
    required this.onTap,
  });

  final double fraction;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ratio = fraction.clamp(0.0, 1.0);
    final pct = (ratio * 100).round();
    final color = ratio >= 0.80
        ? tokens.semanticDanger
        : ratio >= 0.60
        ? tokens.semanticWarning
        : tokens.semanticSuccess;

    return Tooltip(
      message: '上下文占用 $pct%（点击查看用量）',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.fromLTRB(5, 3, 9, 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: tokens.isDark ? 0.16 : 0.10),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: color.withValues(alpha: tokens.isDark ? 0.44 : 0.32), width: 0.85),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CustomPaint(
                    painter: _EvaContextRingPainter(
                      ratio: ratio,
                      color: color,
                      track: color.withValues(alpha: tokens.isDark ? 0.22 : 0.18),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '$pct%',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EvaContextRingPainter extends CustomPainter {
  const _EvaContextRingPainter({required this.ratio, required this.color, required this.track});

  final double ratio;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 3) / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
    if (ratio > 0.005) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * ratio,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EvaContextRingPainter old) =>
      old.ratio != ratio || old.color != color || old.track != track;
}

/// Delicate 1px Rebuild-EVA tactical L-corner bracket overlay (zero clutter, high craft).
class EvaTacticalCornerBox extends StatelessWidget {
  const EvaTacticalCornerBox({
    super.key,
    required this.child,
    required this.accent,
    this.cornerLength = 10,
    this.strokeWidth = 1.15,
  });

  final Widget child;
  final Color accent;
  final double cornerLength;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _TacticalCornerPainter(
        color: accent,
        len: cornerLength,
        stroke: strokeWidth,
      ),
      child: child,
    );
  }
}

class _TacticalCornerPainter extends CustomPainter {
  const _TacticalCornerPainter({required this.color, required this.len, required this.stroke});

  final Color color;
  final double len;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.square;
    const inset = 5.0;
    final l = inset;
    final t = inset;
    final r = size.width - inset;
    final b = size.height - inset;
    if (r <= l + len || b <= t + len) return;
    canvas.drawPath(
      Path()
        ..moveTo(l, t + len)
        ..lineTo(l, t)
        ..lineTo(l + len, t)
        ..moveTo(r - len, b)
        ..lineTo(r, b)
        ..lineTo(r, b - len),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _TacticalCornerPainter old) =>
      old.color != color || old.len != len || old.stroke != stroke;
}
