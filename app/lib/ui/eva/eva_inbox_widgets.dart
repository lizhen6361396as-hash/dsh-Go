import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart' show evaAvatarImageProvider;

/// Tactical Command Deck top bar (switches cleanly to multi-select manage header).
class EvaCommandDeckHeader extends StatelessWidget {
  const EvaCommandDeckHeader({
    super.key,
    required this.eva,
    required this.tokens,
    required this.bgTop,
    required this.connected,
    required this.totalRunning,
    required this.hasEntries,
    required this.manageMode,
    required this.selectedCount,
    required this.allSelected,
    required this.onOpenDrawer,
    required this.onEnterManage,
    required this.onCancelManage,
    required this.onToggleSelectAll,
    required this.onNewTap,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final Color bgTop;
  final bool connected;
  final int totalRunning;
  final bool hasEntries;
  final bool manageMode;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback onOpenDrawer;
  final VoidCallback onEnterManage;
  final VoidCallback onCancelManage;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onNewTap;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Container(
      padding: EdgeInsets.fromLTRB(18, topPad + 12, 12, 8),
      child: manageMode
          ? Row(
              children: [
                TextButton(onPressed: onCancelManage, child: const Text('取消')),
                Expanded(
                  child: Center(
                    child: Text(
                      '已选 $selectedCount 项',
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onToggleSelectAll,
                  child: Text(allSelected ? '全不选' : '全选'),
                ),
              ],
            )
          : Row(
              children: [
                GestureDetector(
                  onTap: onOpenDrawer,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: totalRunning > 0
                                ? tokens.accentPrimary
                                : tokens.hairline,
                            width: totalRunning > 0 ? 1.8 : 1.0,
                          ),
                        ),
                        child: eva.isEva
                            ? ClipOval(
                                child: Image(
                                  image: evaAvatarImageProvider(eva),
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  gaplessPlayback: true,
                                ),
                              )
                            : CircleAvatar(
                                backgroundColor: tokens.accentPrimary.withValues(alpha: 0.14),
                                child: Icon(Icons.auto_awesome_rounded, color: tokens.accentPrimary, size: 20),
                              ),
                      ),
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            color: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                            shape: BoxShape.circle,
                            border: Border.all(color: bgTop, width: 2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenDrawer,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          eva.isEva ? 'EVA Agent' : '工作台',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          connected
                              ? (eva.isEva
                                  ? '${EvaThemeTokens.characterShortLabel(eva.character)} · ${totalRunning > 0 ? '$totalRunning 路运行中' : '在线就绪'}'
                                  : '核心服务已连接')
                              : '等待本机引擎上线…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: connected ? tokens.textSecondary : tokens.semanticWarning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (hasEntries)
                  EvaCleanIconBtn(
                    icon: Icons.checklist_rounded,
                    color: tokens.textMuted,
                    size: 20,
                    tooltip: '批量管理',
                    onTap: onEnterManage,
                  ),
                EvaCleanIconBtn(
                  icon: Icons.add_rounded,
                  color: tokens.textPrimary,
                  size: 26,
                  tooltip: '新建对话 / 蜂巢群',
                  onTap: onNewTap,
                ),
              ],
            ),
    );
  }
}

/// Unified conversation entry shown in the EVA Tactical Command Deck Home.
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
    this.dshSessionId,
    this.badgeTag,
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
  final String? dshSessionId;
  final String? badgeTag;
}

/// Command Deck Quick Launch Composer: type an instruction directly on the home screen,
/// pick target engine (DSH / Antigravity / Claude / Codex / OpenCode), and launch straight into chat!
class EvaQuickCommandBar extends StatelessWidget {
  const EvaQuickCommandBar({
    super.key,
    required this.controller,
    required this.tokens,
    required this.targetKind,
    required this.targetLabel,
    required this.hint,
    required this.onCycleTarget,
    required this.onLaunch,
  });

  final TextEditingController controller;
  final EvaThemeTokens tokens;
  final String targetKind;
  final String targetLabel;
  final String hint;
  final VoidCallback onCycleTarget;
  final VoidCallback onLaunch;

  @override
  Widget build(BuildContext context) {
    return EvaLiquidGlass(
      isDark: tokens.isDark,
      tint: tokens.isDark ? tokens.surface.withValues(alpha: 0.90) : Colors.white.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(24),
      padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
      child: Row(
        children: [
          GestureDetector(
            onTap: onCycleTarget,
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 5, 8, 5),
              decoration: BoxDecoration(
                color: tokens.isDark ? Colors.white.withValues(alpha: 0.07) : tokens.surfaceSoft,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EvaModelBrandIcon(kind: targetKind, size: 17, showBg: false, isDark: tokens.isDark),
                  const SizedBox(width: 4),
                  Text(
                    targetLabel,
                    style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onLaunch(),
              style: TextStyle(fontSize: 13.8, color: tokens.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(fontSize: 13.2, color: tokens.textMuted),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, val, _) => val.text.isEmpty
                ? const SizedBox.shrink()
                : GestureDetector(
                    onTap: controller.clear,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Icon(Icons.close_rounded, size: 16, color: tokens.textMuted),
                    ),
                  ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: onLaunch,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                gradient: tokens.userBubbleGradient,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: tokens.accentPrimary.withValues(alpha: 0.24),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Icon(Icons.arrow_upward_rounded, size: 18, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class EvaInboxRowCard extends StatelessWidget {
  const EvaInboxRowCard({
    super.key,
    required this.entry,
    required this.tokens,
    this.manageMode = false,
    this.selected = false,
    this.onToggleSelect,
  });

  final EvaInboxEntry entry;
  final EvaThemeTokens tokens;
  final bool manageMode;
  final bool selected;
  final VoidCallback? onToggleSelect;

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
    final rowTint = selected
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.09)
        : entry.pinned
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.07 : 0.035)
        : Colors.transparent;

    return RepaintBoundary(
      child: Material(
        color: rowTint,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: manageMode ? onToggleSelect : entry.onTap,
          onLongPress: manageMode ? onToggleSelect : entry.onLongPress,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
            child: Row(
              children: [
                if (manageMode) ...[
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 21,
                    color: selected ? tokens.accentPrimary : tokens.textMuted,
                  ),
                  const SizedBox(width: 10),
                ],
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    EvaModelBrandIcon(kind: entry.kind, size: 42, isDark: tokens.isDark),
                    if (entry.running || entry.pending)
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            color: entry.pending ? tokens.semanticDanger : tokens.semanticSuccess,
                            shape: BoxShape.circle,
                            border: Border.all(color: tokens.canvasBg, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (entry.pinned)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(Icons.push_pin_rounded, size: 12.5, color: tokens.accentPrimary),
                            ),
                          Expanded(
                            child: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_formatTime(entry.updatedMs), style: TextStyle(fontSize: 11.2, color: tokens.textMuted)),
                        ],
                      ),
                      const SizedBox(height: 3.5),
                      Row(
                        children: [
                          if (entry.badgeTag != null)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.2),
                              decoration: BoxDecoration(
                                color: (entry.isHive ? tokens.accentPrimary : tokens.textSecondary)
                                    .withValues(alpha: tokens.isDark ? 0.18 : 0.10),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                entry.badgeTag!,
                                style: TextStyle(
                                  fontSize: 9.8,
                                  fontWeight: FontWeight.w700,
                                  color: entry.isHive ? tokens.accentPrimary : tokens.textSecondary,
                                ),
                              ),
                            ),
                          Expanded(
                            child: Text(
                              entry.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: entry.pending ? tokens.semanticDanger : tokens.textSecondary,
                                fontWeight: entry.pending ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (entry.unread)
                            Container(
                              width: 7.5,
                              height: 7.5,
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
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? tokens.textPrimary : tokens.textMuted,
              ),
            ),
            const SizedBox(height: 5),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              height: 2.2,
              width: selected ? 20 : 0,
              decoration: BoxDecoration(
                color: tokens.accentPrimary,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ],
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
