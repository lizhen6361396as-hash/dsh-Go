import 'package:flutter/material.dart';

import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Unified conversation entry shown in the Unit-03 QQ9 Liquid-Glass Message Home.
class EvaInboxEntry {
  const EvaInboxEntry({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.kind,
    required this.isHive,
    required this.running,
    required this.pending,
    required this.unread,
    required this.pinned,
    required this.updatedMs,
    required this.onTap,
    required this.onLongPress,
  });

  final String key;
  final String title;
  final String subtitle;
  final String kind;
  final bool isHive;
  final bool running;
  final bool pending;
  final bool unread;
  final bool pinned;
  final int updatedMs;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
}

class EvaInboxRowCard extends StatelessWidget {
  const EvaInboxRowCard({super.key, required this.entry, required this.tokens});

  final EvaInboxEntry entry;
  final EvaThemeTokens tokens;

  String _formatTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
    if (diff.inDays < 1) return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '${dt.month}/${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: entry.onTap,
          onLongPress: entry.onLongPress,
          borderRadius: BorderRadius.circular(18),
          child: EvaLiquidBubble(
            isDark: tokens.isDark,
            opacity: tokens.isDark ? 0.84 : 0.94,
            tint: entry.pinned ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.10 : 0.04) : null,
            borderRadius: BorderRadius.circular(18),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    EvaModelBrandIcon(kind: entry.kind, size: 42, isDark: tokens.isDark),
                    if (entry.running || entry.pending)
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: entry.pending ? tokens.semanticDanger : tokens.semanticWarning,
                            shape: BoxShape.circle,
                            border: Border.all(color: tokens.surface, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (entry.pinned)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(Icons.push_pin_rounded, size: 13, color: tokens.accentPrimary),
                            ),
                          if (entry.isHive)
                            Container(
                              margin: const EdgeInsets.only(right: 5),
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: tokens.accentSecondary.withValues(alpha: tokens.isDark ? 0.22 : 0.14),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '蜂巢',
                                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: tokens.accentSecondary),
                              ),
                            ),
                          Expanded(
                            child: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _formatTime(entry.updatedMs),
                            style: TextStyle(fontSize: 11, color: tokens.textMuted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.2,
                                color: entry.pending ? tokens.semanticDanger : tokens.textSecondary,
                                fontWeight: entry.pending ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (entry.unread)
                            Container(
                              width: 8,
                              height: 8,
                              margin: const EdgeInsets.only(left: 6),
                              decoration: BoxDecoration(color: tokens.accentPrimary, shape: BoxShape.circle),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EvaQuickAgentChip extends StatelessWidget {
  const EvaQuickAgentChip({
    super.key,
    required this.kind,
    required this.label,
    required this.tokens,
    required this.onTap,
    this.busy = false,
  });

  final String kind;
  final String label;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 5, 11, 5),
        decoration: BoxDecoration(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: busy ? tokens.semanticWarning : tokens.hairline, width: 0.85),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            EvaModelBrandIcon(kind: kind, size: 20, showBg: false, isDark: tokens.isDark),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
          ],
        ),
      ),
    );
  }
}

class EvaInboxFilterPill extends StatelessWidget {
  const EvaInboxFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
        decoration: BoxDecoration(
          color: selected ? tokens.accentPrimary : tokens.glassFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? tokens.accentPrimary : tokens.hairline, width: 0.85),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.8,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class EvaSheetActionRow extends StatelessWidget {
  const EvaSheetActionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tokens,
    required this.onTap,
  });

  final Widget icon;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: tokens.textMuted),
          ],
        ),
      ),
    );
  }
}
