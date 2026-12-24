import 'package:flutter/material.dart';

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
    this.headerTitle,
    this.headerNumber = '01',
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
  final String? headerTitle;
  final String headerNumber;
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
      padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 0),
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
              height: 54,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // 1:1 `_ref_phone3_zoom.jpg`: bold crimson `01` + heavy `终端对话` (ZERO clunky left box!)
                  // Tap `01` to return to NERV Home or open Command Drawer.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: showHomeBack ? onBackToHome : onOpenDrawer,
                    child: Tooltip(
                      message: showHomeBack ? '返回 NERV 首页' : '打开指挥抽屉与设置',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            headerNumber,
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: compactMode ? 40 : 48,
                              fontWeight: FontWeight.w900,
                              height: 1.02,
                              letterSpacing: -1.2,
                              color: tokens.accentPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            headerTitle ?? '終端對話',
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: compactMode ? 23 : 27,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.3,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  EvaCleanIconBtn(
                    icon: searchOpen ? Icons.close_rounded : Icons.search_rounded,
                    color: searchOpen ? tokens.accentPrimary : tokens.textPrimary,
                    size: 22,
                    tooltip: searchOpen ? '关闭搜索' : '搜索单聊',
                    onTap: onToggleSearch,
                  ),
                  EvaCleanIconBtn(
                    icon: Icons.add_rounded,
                    color: tokens.textPrimary,
                    size: 26,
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
                // 1:1 `_ref_phone3_zoom.jpg`: clean soft rounded-square icon tile behind official brand mark
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: compact ? 34 : 38,
                      height: compact ? 34 : 38,
                      decoration: BoxDecoration(
                        color: tokens.isDark ? const Color(0xFF151923) : const Color(0xFFF7F5EE),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: tokens.isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFF1A1C22).withValues(alpha: 0.06),
                          width: 0.7,
                        ),
                      ),
                      child: Center(
                        child: EvaModelBrandIcon(
                          kind: entry.kind,
                          size: compact ? 24 : 26,
                          showBg: false,
                          isDark: tokens.isDark,
                        ),
                      ),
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
                                fontSize: compact ? 14.8 : 15.5,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(entry.updatedMs),
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w500,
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
