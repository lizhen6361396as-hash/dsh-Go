import 'package:flutter/material.dart';

import 'eva_console_widgets.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Unified 1v1 single-chat entry (STRICTLY excludes all `NERV 指挥部` Hive rooms).
class EvaInboxEntry {
  const EvaInboxEntry({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.kind,
    required this.running,
    required this.pending,
    required this.unread,
    required this.pinned,
    required this.updatedMs,
    required this.onTap,
    required this.onLongPress,
    this.dshSessionId,
    this.coreLabel,
  });

  final String key;
  final String title;
  final String subtitle;
  final String kind;
  final bool running;
  final bool pending;
  final bool unread;
  final bool pinned;
  final int updatedMs;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final String? dshSessionId;
  final String? coreLabel;
}

/// Stark editorial `01 终端对话` header matching Phone 3 of `eva-true-nerv-design-system.jpg`.
/// Includes clean borderless inline search (fixes DSH Go global InputDecorationTheme dark border),
/// zero hardcoded unconfigured agent filter row, and 1.5px NERV vermilion bottom rule.
class EvaSingleChatHeader extends StatelessWidget {
  const EvaSingleChatHeader({
    super.key,
    required this.tokens,
    required this.compactMode,
    required this.showHomeBack,
    required this.searchOpen,
    required this.searchController,
    required this.searchFocus,
    required this.manageMode,
    required this.hasEntries,
    required this.selectedCount,
    required this.allSelected,
    required this.onBackToHome,
    required this.onOpenDrawer,
    required this.onToggleSearch,
    required this.onEnterManage,
    required this.onCancelManage,
    required this.onToggleSelectAll,
    required this.onNewTap,
  });

  final EvaThemeTokens tokens;
  final bool compactMode;
  final bool showHomeBack;
  final bool searchOpen;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final bool manageMode;
  final bool hasEntries;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback onBackToHome;
  final VoidCallback onOpenDrawer;
  final VoidCallback onToggleSearch;
  final VoidCallback onEnterManage;
  final VoidCallback onCancelManage;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onNewTap;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;

    return Container(
      padding: EdgeInsets.fromLTRB(16, topPad + 10, 10, 0),
      color: tokens.canvasBg,
      child: Column(
        children: [
          if (manageMode)
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  TextButton(onPressed: onCancelManage, child: const Text('取消')),
                  Expanded(
                    child: Center(
                      child: Text(
                        '已选 $selectedCount 项',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: tokens.textPrimary),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onToggleSelectAll,
                    child: Text(allSelected ? '全不选' : '全选'),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              height: 46,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (showHomeBack)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: EvaHexIconButton(
                        icon: Icons.home_outlined,
                        color: tokens.textPrimary,
                        borderColor: tokens.hairline,
                        fillColor: tokens.surface,
                        size: 32,
                        tooltip: '返回 NERV 首页',
                        onTap: onBackToHome,
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: EvaHexIconButton(
                        icon: Icons.tune_rounded,
                        color: tokens.textPrimary,
                        borderColor: tokens.hairline,
                        fillColor: tokens.surface,
                        size: 32,
                        tooltip: '指挥抽屉与设置',
                        onTap: onOpenDrawer,
                      ),
                    ),
                  Transform.scale(
                    scaleX: 0.84,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '01',
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: compactMode ? 32 : 38,
                        fontWeight: FontWeight.w900,
                        height: 0.90,
                        letterSpacing: -1.0,
                        color: tokens.accentPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Transform.scale(
                      scaleX: 0.94,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '终端对话',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compactMode ? 19.5 : 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.3,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  EvaCleanIconBtn(
                    icon: searchOpen ? Icons.close_rounded : Icons.search_rounded,
                    color: searchOpen ? tokens.accentPrimary : tokens.textPrimary,
                    size: 21,
                    tooltip: searchOpen ? '关闭搜索' : '搜索单聊',
                    onTap: onToggleSearch,
                  ),
                  if (hasEntries)
                    EvaCleanIconBtn(
                      icon: Icons.checklist_rounded,
                      color: tokens.textSecondary,
                      size: 19.5,
                      tooltip: '批量管理',
                      onTap: onEnterManage,
                    ),
                  EvaCleanIconBtn(
                    icon: Icons.add_rounded,
                    color: tokens.textPrimary,
                    size: 24,
                    tooltip: '新建单聊 / 选择作战核心',
                    onTap: onNewTap,
                  ),
                ],
              ),
            ),

          // Borderless inline search field (explicitly overrides DSH Go global OutlineInputBorder!)
          if (searchOpen && !manageMode)
            Container(
              margin: const EdgeInsets.only(top: 6, bottom: 8, right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: tokens.surface,
                border: Border.all(color: tokens.hairline, width: 0.9),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 17, color: tokens.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: searchController,
                      focusNode: searchFocus,
                      style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                        hintText: '搜索单聊标题或作战核心…',
                        hintStyle: TextStyle(fontSize: 13, color: tokens.textMuted),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: searchController,
                    builder: (_, val, _) => val.text.isEmpty
                        ? const SizedBox.shrink()
                        : GestureDetector(
                            onTap: searchController.clear,
                            child: Icon(Icons.close_rounded, size: 16, color: tokens.textMuted),
                          ),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 6),
          // Crisp 1.5px NERV vermilion divider matching Phone 3
          Container(height: 1.5, color: tokens.accentPrimary),
        ],
      ),
    );
  }
}

/// Refined Phone 3 single-chat row with small 26dp official Combat Core icon,
/// crisp editorial typography, and hairline separators.
class EvaInboxRowCard extends StatelessWidget {
  const EvaInboxRowCard({
    super.key,
    required this.entry,
    required this.tokens,
    this.compact = false,
    this.manageMode = false,
    this.selected = false,
    this.onToggleSelect,
  });

  final EvaInboxEntry entry;
  final EvaThemeTokens tokens;
  final bool compact;
  final bool manageMode;
  final bool selected;
  final VoidCallback? onToggleSelect;

  String _formatTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '${dt.month}/${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    final rowBg = selected
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.16 : 0.08)
        : entry.pinned
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.06 : 0.03)
        : Colors.transparent;

    return RepaintBoundary(
      child: Material(
        color: rowBg,
        child: InkWell(
          onTap: manageMode ? onToggleSelect : entry.onTap,
          onLongPress: manageMode ? onToggleSelect : entry.onLongPress,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: compact ? 10 : 12),
            child: Row(
              children: [
                if (manageMode) ...[
                  Icon(
                    selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    size: 19,
                    color: selected ? tokens.accentPrimary : tokens.textMuted,
                  ),
                  const SizedBox(width: 10),
                ],
                // Small refined 26dp official Combat Core icon (never oversized 44dp!)
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    EvaModelBrandIcon(
                      kind: entry.kind,
                      size: compact ? 24 : 26,
                      showBg: false,
                      isDark: tokens.isDark,
                    ),
                    if (entry.running || entry.pending)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: entry.pending ? tokens.semanticDanger : tokens.semanticSuccess,
                            shape: BoxShape.circle,
                            border: Border.all(color: tokens.canvasBg, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (entry.pinned)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(Icons.push_pin_rounded, size: 11.5, color: tokens.accentPrimary),
                            ),
                          Expanded(
                            child: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 13.8 : 14.6,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(entry.updatedMs),
                            style: TextStyle(
                              fontSize: 11.2,
                              color: tokens.textMuted,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2.5),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 11.6 : 12.2,
                                color: entry.pending ? tokens.semanticDanger : tokens.textSecondary,
                                fontWeight: entry.pending ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (entry.unread)
                            Container(
                              width: 6.5,
                              height: 6.5,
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
