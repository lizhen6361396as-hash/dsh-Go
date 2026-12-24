import 'package:flutter/material.dart';

import 'eva_theme.dart';

/// Exclusive 2-Tab EVA Slanted Bottom Dock matching Phone 3 of `eva-true-nerv-design-system.jpg`:
/// - Left: true parallelogram slanted tab (`01 对话`, matte black fill when active)
/// - Center: crimson octagonal/hexagonal `+` button
/// - Right: matching slanted tab with top & bottom crisp vermilion hairline rules (`02 指挥部`)
class EvaBottomChamferBar extends StatelessWidget {
  const EvaBottomChamferBar({
    super.key,
    required this.tokens,
    required this.activeIndex,
    required this.chatPending,
    required this.hivePending,
    required this.onSelectChat,
    required this.onSelectHive,
    required this.onTapNew,
  });

  final EvaThemeTokens tokens;
  final int activeIndex;
  final int chatPending;
  final int hivePending;
  final VoidCallback onSelectChat;
  final VoidCallback onSelectHive;
  final VoidCallback onTapNew;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final barBg = tokens.canvasBg;

    return Container(
      color: barBg,
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad > 0 ? bottomPad + 4 : 10),
      child: Row(
        children: [
          Expanded(
            child: _SlantedDockTab(
              number: '01',
              label: '对话',
              active: activeIndex == 0,
              badge: chatPending,
              tokens: tokens,
              onTap: onSelectChat,
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: onTapNew,
            child: Tooltip(
              message: '新建对话 / 作战核心',
              child: SizedBox(
                width: 44,
                height: 44,
                child: CustomPaint(
                  painter: _OctagonPlusPainter(fill: tokens.accentPrimary),
                  child: const Center(
                    child: Icon(Icons.add_rounded, size: 22, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _SlantedDockTab(
              number: '02',
              label: '指挥部',
              active: activeIndex == 1,
              badge: hivePending,
              tokens: tokens,
              onTap: onSelectHive,
            ),
          ),
        ],
      ),
    );
  }
}

class _SlantedDockTab extends StatelessWidget {
  const _SlantedDockTab({
    required this.number,
    required this.label,
    required this.active,
    required this.badge,
    required this.tokens,
    required this.onTap,
  });

  final String number;
  final String label;
  final bool active;
  final int badge;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fill = active
        ? (tokens.isDark ? tokens.accentPrimary : const Color(0xFF14161D))
        : Colors.transparent;
    final ruleColor = active
        ? Colors.transparent
        : (tokens.isDark ? tokens.accentPrimary.withValues(alpha: 0.65) : tokens.accentPrimary.withValues(alpha: 0.55));
    final fg = active ? Colors.white : tokens.textPrimary;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 36,
        child: CustomPaint(
          painter: _SlantedDockPainter(fill: fill, ruleColor: ruleColor),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.scale(
                scaleX: 0.90,
                child: Text(
                  number,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.3,
                    color: fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                  color: fg,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  color: active ? Colors.white : tokens.accentPrimary,
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: active ? (tokens.isDark ? tokens.accentPrimary : const Color(0xFF14161D)) : Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SlantedDockPainter extends CustomPainter {
  const _SlantedDockPainter({required this.fill, required this.ruleColor});

  final Color fill;
  final Color ruleColor;

  @override
  void paint(Canvas canvas, Size size) {
    const slant = 12.0;
    final w = size.width;
    final h = size.height;
    if (fill != Colors.transparent) {
      final path = Path()
        ..moveTo(slant, 0)
        ..lineTo(w, 0)
        ..lineTo(w - slant, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(path, Paint()..color = fill);
    }
    if (ruleColor != Colors.transparent) {
      final p = Paint()
        ..color = ruleColor
        ..strokeWidth = 1.05;
      // Top & bottom crisp slanted vermilion rules matching Phone 3's right tab!
      canvas.drawLine(Offset(slant, 0.5), Offset(w, 0.5), p);
      canvas.drawLine(Offset(0, h - 0.5), Offset(w - slant, h - 0.5), p);
    }
  }

  @override
  bool shouldRepaint(covariant _SlantedDockPainter old) => old.fill != fill || old.ruleColor != ruleColor;
}

class _OctagonPlusPainter extends CustomPainter {
  const _OctagonPlusPainter({required this.fill});

  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.width * 0.28;
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(c, 0)
      ..lineTo(w - c, 0)
      ..lineTo(w, c)
      ..lineTo(w, h - c)
      ..lineTo(w - c, h)
      ..lineTo(c, h)
      ..lineTo(0, h - c)
      ..lineTo(0, c)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(covariant _OctagonPlusPainter old) => old.fill != fill;
}
