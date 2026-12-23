import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../hive/hive_front.dart';
import '../hive/new_room_sheet.dart';
import '../hive/room_page.dart';
import 'eva_hive_canvas.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Tab 2: Unit-03 NERV Command Center ("NERV 指挥部") backed 100% by DSH Go's real [hiveProvider].
/// First screen leads with: Pending Decisions -> Expandable NERV Hex Canvas -> Quick Templates
/// -> Segmented-Progress Room Cards -> Live Cross-Room Feed.
class EvaHiveTab extends ConsumerStatefulWidget {
  const EvaHiveTab({super.key, required this.onOpenDrawer});

  final VoidCallback onOpenDrawer;

  @override
  ConsumerState<EvaHiveTab> createState() => _EvaHiveTabState();
}

class _EvaHiveTabState extends ConsumerState<EvaHiveTab> {
  String? _selectedCellId;
  bool _canvasExpanded = true;

  Future<void> _createRoom({String? initialText, bool initialEach = false}) async {
    Feel.tick();
    final roomId = await showNewRoomSheet(context, initialText: initialText, initialEach: initialEach);
    if (!mounted || roomId == null) return;
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  void _openRoom(String roomId) {
    Feel.tick();
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  void _onTapCell(HiveCell cell, HiveModel model) {
    Feel.tick();
    setState(() => _selectedCellId = cell.id);
    if (cell.room != null && model.rooms.any((r) => r.id == cell.room)) {
      _openRoom(cell.room!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final pal = EvaHivePalette(tokens: tokens, standard: eva.isStandard);
    final model = ref.watch(hiveProvider);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    final agentCells = model.cells.values.where((c) => !c.isYou).toList();
    final busyCount = agentCells.where((c) => c.busy).length;
    final rooms = [...model.rooms]..sort((a, b) => b.last.compareTo(a.last));
    final pendingRooms = rooms.where((r) => r.question != null).toList();
    final recentEvents = model.events.reversed.take(8).toList();

    return HiveInFront(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [pal.bgTop, pal.bg, pal.bgBottom],
          ),
        ),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, (bottomPad > 0 ? bottomPad : 12) + 92),
          children: [
            // Full-bleed Unit-03 NERV Header
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              tokens.hiveTitle(standard: eva.isStandard),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                color: pal.textPrimary,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                          if (eva.isEva) ...[
                            const SizedBox(width: 8),
                            EvaCodeBadge(tokens: tokens),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${agentCells.length} 个模型节点 · $busyCount 个在忙 · ${rooms.length} 个协作群',
                        style: TextStyle(fontSize: 12.2, color: pal.textSecondary),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: widget.onOpenDrawer,
                  child: Container(
                    width: 38,
                    height: 38,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: pal.cardBorder, width: 0.85),
                    ),
                    child: Icon(Icons.tune_rounded, size: 18.5, color: pal.textPrimary),
                  ),
                ),
                GestureDetector(
                  onTap: () => unawaited(_createRoom()),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      gradient: tokens.userBubbleGradient,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.accentPrimary.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 17, color: Colors.white),
                        SizedBox(width: 4),
                        Text('新建群', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            // 1) First-screen Priority: Pending Decisions
            if (pendingRooms.isNotEmpty) ...[
              const SizedBox(height: 14),
              EvaLiquidGlass(
                isDark: isDark,
                tint: pal.nervRed.withValues(alpha: isDark ? 0.16 : 0.09),
                borderRadius: BorderRadius.circular(20),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.gavel_rounded, size: 16, color: pal.nervRed),
                        const SizedBox(width: 6),
                        Text(
                          '待你拍板 (${pendingRooms.length})',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: pal.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final room in pendingRooms)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          onTap: () => _openRoom(room.id),
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: pal.cardBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: pal.nervRed.withValues(alpha: 0.35), width: 0.8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        room.view.title.isNotEmpty ? room.view.title : '蜂巢协作群',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.2,
                                          fontWeight: FontWeight.w700,
                                          color: pal.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        room.question?.title ?? '有决策正在等待你回复',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: pal.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: pal.nervRed,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    '拍板',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],

            // 2) Unit-03 Hexagonal Honeycomb Topology Canvas (collapsible)
            const SizedBox(height: 14),
            EvaLiquidGlass(
              isDark: isDark,
              tint: pal.cardBg,
              borderRadius: BorderRadius.circular(22),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.hexagon_outlined, size: 16, color: pal.amber),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '节点蜂巢拓扑',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: pal.textPrimary),
                        ),
                      ),
                      Text(
                        'AGY 蜂巢硬锁 1 路',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: pal.textMuted),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => setState(() => _canvasExpanded = !_canvasExpanded),
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            _canvasExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                            size: 19,
                            color: pal.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_canvasExpanded) ...[
                    const SizedBox(height: 4),
                    EvaHiveHexCanvas(
                      model: model,
                      pal: pal,
                      selectedCellId: _selectedCellId,
                      enableMotion: eva.effectiveEnableMotion,
                      onTapCell: (cell) => _onTapCell(cell, model),
                    ),
                  ],
                ],
              ),
            ),

            // 3) 3 Real Low-Friction Collaboration Templates (prefill prompt + mode)
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  _TemplatePill(
                    icon: Icons.architecture_rounded,
                    label: '方案评审群',
                    pal: pal,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【方案评审】请各位模型分别从架构合理性、风险边界、性能开销与落地成本评审以下方案，并给出明确拍板建议：\n',
                      ),
                    ),
                  ),
                  _TemplatePill(
                    icon: Icons.code_rounded,
                    label: '编码审查群',
                    pal: pal,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【编码审查】请分工完成代码评审（正确性 / 边界条件 / 并发与安全隐患 / 性能），列出分级问题与修复补丁：\n',
                      ),
                    ),
                  ),
                  _TemplatePill(
                    icon: Icons.compare_arrows_rounded,
                    label: '多模型独答对比',
                    pal: pal,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【独答对比】请各位模型先独立给出完整方案与关键依据，再由主控对比差异并收敛最优解：\n',
                        initialEach: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 4) Adaptive Collaboration Rooms with Segmented Progress
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  '协作群 (${rooms.length})',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.textPrimary),
                ),
                const Spacer(),
                Text('点按进入群聊看板', style: TextStyle(fontSize: 11.5, color: pal.textMuted)),
              ],
            ),
            const SizedBox(height: 8),
            if (rooms.isEmpty)
              EvaLiquidGlass(
                isDark: isDark,
                tint: pal.cardBg,
                borderRadius: BorderRadius.circular(20),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
                child: Column(
                  children: [
                    Icon(Icons.hexagon_outlined, size: 36, color: pal.amber.withValues(alpha: 0.72)),
                    const SizedBox(height: 8),
                    Text(
                      '还没有协作群',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: pal.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '拉上 Antigravity、DeepSeek、OpenCode 或 Claude 一起评审方案、并行查错。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.2, color: pal.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => unawaited(_createRoom()),
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('发起第一个协作群'),
                    ),
                  ],
                ),
              )
            else
              for (final room in rooms)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _HiveRoomCard(room: room, pal: pal, onTap: () => _openRoom(room.id)),
                ),

            // 5) Live Cross-Room Activity Stream
            if (recentEvents.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '实时跨群动态',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.textPrimary),
              ),
              const SizedBox(height: 8),
              EvaLiquidGlass(
                isDark: isDark,
                tint: pal.cardBg,
                borderRadius: BorderRadius.circular(20),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Column(
                  children: [
                    for (int i = 0; i < recentEvents.length; i++) ...[
                      if (i > 0) Divider(height: 12, color: pal.cardBorder),
                      InkWell(
                        onTap: recentEvents[i].room == null ? null : () => _openRoom(recentEvents[i].room!),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            EvaModelBrandIcon(
                              kind: model.cells[recentEvents[i].from]?.agent ?? recentEvents[i].from,
                              size: 22,
                              isDark: isDark,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    model.cells[recentEvents[i].from]?.name ?? recentEvents[i].from,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: pal.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    recentEvents[i].headline,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, height: 1.35, color: pal.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TemplatePill extends StatelessWidget {
  const _TemplatePill({
    required this.icon,
    required this.label,
    required this.pal,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final EvaHivePalette pal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: pal.cardBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: pal.cardBorder, width: 0.85),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14.5, color: pal.accent),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.textPrimary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _HiveRoomCard extends StatelessWidget {
  const _HiveRoomCard({required this.room, required this.pal, required this.onTap});

  final HiveRoom room;
  final EvaHivePalette pal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tasks = room.view.tasks.values.toList();
    final seats = room.view.seats.values.toList();
    final lastSay = room.view.records.reversed.where((r) => (r.say ?? '').trim().isNotEmpty).firstOrNull?.say?.trim();
    final hasQuestion = room.question != null;

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: EvaLiquidGlass(
          isDark: pal.isDark,
          tint: pal.cardBg,
          borderRadius: BorderRadius.circular(20),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: seats.isEmpty ? 28 : (26 + (seats.length.clamp(1, 4) - 1) * 16).toDouble(),
                    height: 28,
                    child: Stack(
                      children: [
                        if (seats.isEmpty)
                          EvaModelBrandIcon(kind: 'dsh', size: 26, isDark: pal.isDark)
                        else
                          for (int i = 0; i < seats.length.clamp(0, 4); i++)
                            Positioned(
                              left: i * 16.0,
                              child: EvaModelBrandIcon(kind: seats[i].agent, size: 26, isDark: pal.isDark),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          room.view.title.isNotEmpty ? room.view.title : '协作群 ${room.id.substring(0, 6)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: pal.textPrimary),
                        ),
                        Text(
                          '${seats.length} 个席位${tasks.isNotEmpty ? ' · 完成 ${room.done}/${tasks.length}' : ''}',
                          style: TextStyle(fontSize: 11.5, color: pal.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: (hasQuestion
                              ? pal.nervRed
                              : room.finished
                              ? pal.nervGreen
                              : pal.amber)
                          .withValues(alpha: pal.isDark ? 0.22 : 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      hasQuestion
                          ? '待拍板'
                          : room.view.paused
                          ? '已暂停'
                          : room.finished
                          ? '已完成'
                          : '协作中',
                      style: TextStyle(
                        fontSize: 10.8,
                        fontWeight: FontWeight.w700,
                        color: hasQuestion
                            ? pal.nervRed
                            : room.finished
                            ? pal.nervGreen
                            : pal.amber,
                      ),
                    ),
                  ),
                ],
              ),
              if (tasks.isNotEmpty) ...[
                const SizedBox(height: 10),
                EvaSegmentedProgress(tasks: tasks, pal: pal),
              ],
              if (lastSay != null && lastSay.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  lastSay,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.2, height: 1.38, color: pal.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
