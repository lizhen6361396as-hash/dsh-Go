import 'package:flutter/material.dart';

import 'eva_theme.dart';

/// Exclusive 2-Tab EVA Chamfered Bottom Dock matching `eva-true-nerv-design-system.jpg` Phone 3:
/// Left: chamfered `01 对话` | Center: vermilion hexagonal `+` | Right: chamfered `02 指挥部`.
/// Strictly omits any 3rd `能力` tab.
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
    final barBg = tokens.isDark
        ? const Color(0xFF0E1118).withValues(alpha: 0.96)
        : const Color(0xFFF6F5F0).withValues(alpha: 0.97);

    return Container(
      decoration: BoxDecoration(
        color: barBg,
        border: Border(top: BorderSide(color: tokens.hairline, width: 0.85)),
      ),
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad > 0 ? bottomPad + 4 : 10),
      child: Row(
        children: [
          Expanded(
            child: _ChamferDockTab(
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
                width: 46,
                height: 40,
                child: CustomPaint(
                  painter: _CenterHexButtonPainter(fill: tokens.accentPrimary),
                  child: const Center(
                    child: Icon(Icons.add_rounded, size: 22, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _ChamferDockTab(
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

class _ChamferDockTab extends StatelessWidget {
  const _ChamferDockTab({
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
        : (tokens.isDark ? const Color(0xFF181C26) : const Color(0xFFECEAE2));
    final border = active
        ? (tokens.isDark ? const Color(0xFFFF7A6B) : const Color(0xFF14161D))
        : tokens.hairline;
    final fg = active ? Colors.white : tokens.textSecondary;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 38,
        child: CustomPaint(
          painter: _ChamferTabPainter(fill: fill, border: border),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                number,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.2,
                  color: active ? Colors.white : tokens.accentPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: fg,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: active ? Colors.white : tokens.semanticDanger,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: active ? tokens.accentPrimary : Colors.white,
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

class _ChamferTabPainter extends CustomPainter {
  const _ChamferTabPainter({required this.fill, required this.border});

  final Color fill;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    const slant = 11.0;
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(slant, 0.5)
      ..lineTo(w - 0.5, 0.5)
      ..lineTo(w - slant, h - 0.5)
      ..lineTo(0.5, h - 0.5)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
  }

  @override
  bool shouldRepaint(covariant _ChamferTabPainter old) => old.fill != fill || old.border != border;
}

class _CenterHexButtonPainter extends CustomPainter {
  const _CenterHexButtonPainter({required this.fill});

  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final rx = size.width * 0.48;
    final ry = size.height * 0.48;
    final path = Path()
      ..moveTo(cx - rx * 0.55, cy - ry)
      ..lineTo(cx + rx * 0.55, cy - ry)
      ..lineTo(cx + rx, cy)
      ..lineTo(cx + rx * 0.55, cy + ry)
      ..lineTo(cx - rx * 0.55, cy + ry)
      ..lineTo(cx - rx, cy)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(covariant _CenterHexButtonPainter old) => old.fill != fill;
}
