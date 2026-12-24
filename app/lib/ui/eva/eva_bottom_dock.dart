import 'package:flutter/material.dart';

import '../common/pressable.dart';
import 'eva_theme.dart';

/// Tactile 5-key EVA Precision Tactical Bottom Dock for the `01 終端對話` list & `02 NERV 指揮部`:
/// - `00 主页` (returns to White Gallery / Dark Cockpit Home)
/// - `01 对话` (unified single-chat list with pending badge)
/// - Center dual-ring beveled crimson octagon `+` (quick new chat / combat cores)
/// - `02 指挥部` (NERV multi-agent honeycomb hive with pending badge)
/// - `03 核心` (dedicated independent Agent workspace switcher)
class EvaBottomChamferBar extends StatelessWidget {
  const EvaBottomChamferBar({
    super.key,
    required this.tokens,
    required this.activeIndex,
    required this.chatPending,
    required this.hivePending,
    required this.onSelectHome,
    required this.onSelectChat,
    required this.onSelectHive,
    required this.onSelectCores,
    required this.onTapNew,
  });

  final EvaThemeTokens tokens;
  final int activeIndex;
  final int chatPending;
  final int hivePending;
  final VoidCallback onSelectHome;
  final VoidCallback onSelectChat;
  final VoidCallback onSelectHive;
  final VoidCallback onSelectCores;
  final VoidCallback onTapNew;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final isDark = tokens.isDark;
    final deckFill = isDark ? const Color(0xFF10151F) : const Color(0xFFFAF7F0);
    final deckBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFF1A1C22).withValues(alpha: 0.16);

    return Container(
      color: tokens.canvasBg,
      padding: EdgeInsets.fromLTRB(12, 6, 12, bottomPad > 0 ? bottomPad + 4 : 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        decoration: BoxDecoration(
          color: deckFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: deckBorder, width: 1.0),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: _TacticalDockKey(
                code: '00',
                label: '主页',
                icon: Icons.dashboard_outlined,
                activeIcon: Icons.dashboard_rounded,
                active: false,
                badge: 0,
                tokens: tokens,
                onTap: onSelectHome,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _TacticalDockKey(
                code: '01',
                label: '对话',
                icon: Icons.chat_bubble_outline_rounded,
                activeIcon: Icons.chat_bubble_rounded,
                active: activeIndex == 0,
                badge: chatPending,
                tokens: tokens,
                onTap: onSelectChat,
              ),
            ),
            const SizedBox(width: 8),
            Pressable(
              child: GestureDetector(
                onTap: onTapNew,
                child: Tooltip(
                  message: '新建对话 / 作战核心',
                  child: Container(
                    width: 48,
                    height: 44,
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: tokens.accentPrimary.withValues(alpha: isDark ? 0.45 : 0.30),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: CustomPaint(
                      painter: _OctagonPlusPainter(
                        fill: tokens.accentPrimary,
                        rimColor: Colors.white.withValues(alpha: 0.55),
                      ),
                      child: const Center(
                        child: Icon(Icons.add_rounded, size: 24, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _TacticalDockKey(
                code: '02',
                label: '指挥部',
                icon: Icons.hexagon_outlined,
                activeIcon: Icons.hexagon_rounded,
                active: activeIndex == 1,
                badge: hivePending,
                tokens: tokens,
                onTap: onSelectHive,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _TacticalDockKey(
                code: '03',
                label: '核心',
                icon: Icons.hub_outlined,
                activeIcon: Icons.hub_rounded,
                active: false,
                badge: 0,
                tokens: tokens,
                onTap: onSelectCores,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TacticalDockKey extends StatelessWidget {
  const _TacticalDockKey({
    required this.code,
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.active,
    required this.badge,
    required this.tokens,
    required this.onTap,
  });

  final String code;
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final int badge;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = tokens.isDark;
    final bg = active
        ? (isDark ? tokens.accentPrimary.withValues(alpha: 0.20) : const Color(0xFF161922))
        : Colors.transparent;
    final border = active
        ? (isDark ? tokens.accentPrimary.withValues(alpha: 0.65) : const Color(0xFF161922))
        : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFF1A1C22).withValues(alpha: 0.06));
    final fg = active
        ? (isDark ? Colors.white : Colors.white)
        : tokens.textSecondary;

    return Pressable(
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: border, width: active ? 1.0 : 0.7),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(active ? activeIcon : icon, size: 16.5, color: active ? (isDark ? tokens.accentPrimary : Colors.white) : fg),
                        const SizedBox(width: 2.5),
                        Text(
                          code,
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? (isDark ? tokens.accentPrimary : Colors.white.withValues(alpha: 0.72))
                                : tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
              if (active)
                Positioned(
                  bottom: 0,
                  left: 12,
                  right: 12,
                  height: 2.2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.accentPrimary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              if (badge > 0)
                Positioned(
                  top: 3,
                  right: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                    decoration: BoxDecoration(
                      color: tokens.accentPrimary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge > 99 ? '99+' : '$badge',
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OctagonPlusPainter extends CustomPainter {
  const _OctagonPlusPainter({required this.fill, required this.rimColor});

  final Color fill;
  final Color rimColor;

  Path _octPath(double inset, double w, double h) {
    final c = (w - inset * 2) * 0.28;
    return Path()
      ..moveTo(inset + c, inset)
      ..lineTo(w - inset - c, inset)
      ..lineTo(w - inset, inset + c)
      ..lineTo(w - inset, h - inset - c)
      ..lineTo(w - inset - c, h - inset)
      ..lineTo(inset + c, h - inset)
      ..lineTo(inset, h - inset - c)
      ..lineTo(inset, inset + c)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final outer = _octPath(0, size.width, size.height);
    canvas.drawPath(outer, Paint()..color = fill);
    final inner = _octPath(3.0, size.width, size.height);
    canvas.drawPath(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = rimColor,
    );
  }

  @override
  bool shouldRepaint(covariant _OctagonPlusPainter old) => old.fill != fill || old.rimColor != rimColor;
}
