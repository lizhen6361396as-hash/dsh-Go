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
      padding: EdgeInsets.fromLTRB(16, topPad + 10, 10, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.hairline, width: 0.65)),
      ),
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
                                ? tokens.accentSecondary
                                : tokens.accentPrimary.withValues(alpha: 0.65),
                            width: totalRunning > 0 ? 2.0 : 1.4,
                          ),
                        ),
                        child: eva.isEva
                            ? ClipOval(
                                child: Image(
                                  image: evaAvatarImageProvider(eva),
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  gaplessPlayback: true,
                                ),
                              )
                            : CircleAvatar(
                                backgroundColor: tokens.accentPrimary.withValues(alpha: 0.16),
                                child: Icon(Icons.auto_awesome_rounded, color: tokens.accentPrimary, size: 20),
                              ),
                      ),
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          width: 12,
                          height: 12,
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
                        Row(
                          children: [
                            Text(
                              eva.isEva ? 'EVA 指挥台' : '工作台',
                              style: TextStyle(
                                fontSize: 19.5,
                                fontWeight: FontWeight.w800,
                                color: tokens.textPrimary,
                                letterSpacing: -0.2,
                              ),
                            ),
                            if (eva.isEva) ...[
                              const SizedBox(width: 8),
                              EvaCodeBadge(tokens: tokens),
                            ],
                          ],
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          connected
                              ? (eva.isEva ? '${tokens.displayTitle} 待命 · 点头像拉出指挥抽屉' : '核心服务已连接')
                              : '等待本机引擎上线…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.4,
                            color: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (hasEntries)
                  EvaCleanIconBtn(
                    icon: Icons.checklist_rounded,
                    color: tokens.textSecondary,
                    size: 21,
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

/// Rebuild-EVA Tactical Telemetry Strip: live online/running/pending/hive glance at a single row.
class EvaTelemetryStrip extends StatelessWidget {
  const EvaTelemetryStrip({
    super.key,
    required this.tokens,
    required this.connected,
    required this.runningCount,
    required this.pendingCount,
    required this.hiveCount,
    required this.onTapRunning,
    required this.onTapPending,
    required this.onTapHive,
  });

  final EvaThemeTokens tokens;
  final bool connected;
  final int runningCount;
  final int pendingCount;
  final int hiveCount;
  final VoidCallback onTapRunning;
  final VoidCallback onTapPending;
  final VoidCallback onTapHive;

  @override
  Widget build(BuildContext context) {
    return EvaTacticalCornerBox(
      accent: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.50 : 0.36),
      cornerLength: 9,
      child: EvaLiquidGlass(
        isDark: tokens.isDark,
        tint: tokens.glassFill,
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(
          children: [
            _MetricCell(
              label: '核心同步',
              value: connected ? 'ONLINE' : 'STANDBY',
              color: connected ? tokens.semanticSuccess : tokens.semanticWarning,
              tokens: tokens,
            ),
            _DividerLine(color: tokens.hairline),
            _MetricCell(
              label: '运行中',
              value: '$runningCount',
              color: runningCount > 0 ? tokens.accentSecondary : tokens.textPrimary,
              tokens: tokens,
              onTap: onTapRunning,
            ),
            _DividerLine(color: tokens.hairline),
            _MetricCell(
              label: '待拍板',
              value: '$pendingCount',
              color: pendingCount > 0 ? tokens.semanticDanger : tokens.textPrimary,
              tokens: tokens,
              onTap: onTapPending,
            ),
            _DividerLine(color: tokens.hairline),
            _MetricCell(
              label: '蜂巢群',
              value: '$hiveCount',
              color: tokens.accentPrimary,
              tokens: tokens,
              onTap: onTapHive,
            ),
          ],
        ),
      ),
    );
  }
}

class _DividerLine extends StatelessWidget {
  const _DividerLine({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(width: 0.8, height: 22, color: color);
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.value,
    required this.color,
    required this.tokens,
    this.onTap,
  });

  final String label;
  final String value;
  final Color color;
  final EvaThemeTokens tokens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: color, letterSpacing: 0.3),
            ),
            const SizedBox(height: 1),
            Text(label, style: TextStyle(fontSize: 10.2, color: tokens.textMuted)),
          ],
        ),
      ),
    );
  }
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
      tint: tokens.glassFill,
      borderRadius: BorderRadius.circular(20),
      padding: const EdgeInsets.fromLTRB(8, 7, 7, 7),
      child: Row(
        children: [
          GestureDetector(
            onTap: onCycleTarget,
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 5, 9, 5),
              decoration: BoxDecoration(
                color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.accentPrimary.withValues(alpha: 0.32), width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EvaModelBrandIcon(kind: targetKind, size: 18, showBg: false, isDark: tokens.isDark),
                  const SizedBox(width: 5),
                  Text(
                    targetLabel,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                  ),
                  Icon(Icons.unfold_more_rounded, size: 14, color: tokens.textMuted),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onLaunch(),
              style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(fontSize: 13, color: tokens.textMuted),
              ),
            ),
          ),
          const SizedBox(width: 6),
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
                    color: tokens.accentPrimary.withValues(alpha: 0.26),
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
    return RepaintBoundary(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: manageMode ? onToggleSelect : entry.onTap,
          onLongPress: manageMode ? onToggleSelect : entry.onLongPress,
          borderRadius: BorderRadius.circular(18),
          child: EvaLiquidBubble(
            isDark: tokens.isDark,
            opacity: tokens.isDark ? 0.84 : 0.94,
            tint: selected
                ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.22 : 0.12)
                : entry.pinned
                ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.10 : 0.04)
                : null,
            borderRadius: BorderRadius.circular(18),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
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
                          if (entry.badgeTag != null)
                            Container(
                              margin: const EdgeInsets.only(right: 5),
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: (entry.isHive ? tokens.accentSecondary : tokens.accentPrimary)
                                    .withValues(alpha: tokens.isDark ? 0.22 : 0.13),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                entry.badgeTag!,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: entry.isHive ? tokens.accentSecondary : tokens.accentPrimary,
                                ),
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
                          Text(_formatTime(entry.updatedMs), style: TextStyle(fontSize: 11, color: tokens.textMuted)),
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
