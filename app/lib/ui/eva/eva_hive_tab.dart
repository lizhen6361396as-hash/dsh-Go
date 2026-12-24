import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../hive/hive_front.dart';
import '../hive/new_room_sheet.dart';
import '../hive/room_page.dart';
import 'eva_console_widgets.dart';
import 'eva_hive_canvas.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Tab 2 (`屏 05 · 02 NERV 指揮部`): Unit-03 Borderless Honeycomb Hive backed 100% by [hiveProvider].
/// - Top header ONLY uses EVA Matisse Traditional (`02 NERV 指揮部`); all templates, cards,
///   room lists, and cross-room feed use clean Simplified Sans-Serif.
/// - Borderless hexagonal honeycomb topology floats directly over the linen/obsidian canvas
///   with zero heavy dark orange radar frame.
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

    final agentCells = model.cells.values.where((c) => !c.isYou).toList();
    final busyCount = agentCells.where((c) => c.busy).length;
    final rooms = [...model.rooms]..sort((a, b) => b.last.compareTo(a.last));
    final pendingRooms = rooms.where((r) => r.question != null).toList();
    final recentEvents = model.events.reversed.take(8).toList();
    final cardFill = isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5);
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFF1A1C22).withValues(alpha: 0.10);

    return HiveInFront(
      child: Container(
        color: tokens.canvasBg,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 28),
          children: [
            // EVA Traditional Top Page Header ONLY
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  '02',
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                    height: 1.0,
                    letterSpacing: -1.0,
                    color: tokens.accentPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              eva.isStandard ? '多模型協作' : 'NERV 指揮部',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                                color: pal.textPrimary,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: pal.amber.withValues(alpha: isDark ? 0.18 : 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'MAGI · ${agentCells.length.toString().padLeft(2, '0')}',
                              style: TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 9.8,
                                fontWeight: FontWeight.w700,
                                color: pal.amber,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${agentCells.length} 个协作席位 · $busyCount 运行中 · AGY 硬锁 1 路',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.8, color: pal.textSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '新建协作群',
                  onPressed: () => unawaited(_createRoom()),
                  icon: Icon(Icons.add_circle_outline_rounded, size: 24, color: tokens.accentPrimary),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpenDrawer,
                  child: Tooltip(
                    message: '打开指挥抽屉与设置',
                    child: SizedBox(
                      width: 38,
                      height: 38,
                      child: Image.asset(
                        'assets/eva/nerv-emblem.png',
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Icon(Icons.tune_rounded, size: 22, color: tokens.accentPrimary),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(height: 1.3, color: tokens.accentPrimary.withValues(alpha: isDark ? 0.80 : 0.72)),

            // 1) First-screen Priority: Pending Decisions Banner (clean soft editorial alert card)
            if (pendingRooms.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: pal.nervRed.withValues(alpha: isDark ? 0.14 : 0.06),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: pal.nervRed.withValues(alpha: 0.40), width: 0.9),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EvaHazardStripe(width: 18, height: 8, color: pal.nervRed),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '待你拍板 (${pendingRooms.length})',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: pal.nervRed),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final room in pendingRooms)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => _openRoom(room.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: cardFill,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: pal.nervRed.withValues(alpha: 0.26), width: 0.8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        room.view.title.isNotEmpty ? room.view.title : 'NERV 协作群',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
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
                                    borderRadius: BorderRadius.circular(7),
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

            // 2) Unit-03 Borderless Hexagonal Honeycomb Canvas (ZERO dark orange frame!)
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: busyCount > 0 ? pal.amber : pal.nervGreen,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '蜂巢实时拓扑',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: pal.textSecondary),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => setState(() => _canvasExpanded = !_canvasExpanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _canvasExpanded ? '收起蜂巢' : '展开蜂巢',
                          style: TextStyle(fontSize: 11.5, color: pal.textMuted),
                        ),
                        Icon(
                          _canvasExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: pal.textMuted,
                        ),
                      ],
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
              const SizedBox(height: 6),
              _HiveActivityPulseStrip(
                eventCount: model.events.length,
                busyCount: busyCount,
                pal: pal,
                cardFill: cardFill,
                cardBorder: cardBorder,
              ),
            ],

            // 3) Clean 3-Column Simplified Quick Template Cards
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _TemplatePill(
                    icon: Icons.architecture_rounded,
                    label: '方案评审',
                    pal: pal,
                    cardFill: cardFill,
                    cardBorder: cardBorder,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【方案评审】请各位模型分别从架构合理性、风险边界、性能开销与落地成本评审以下方案，并给出明确拍板建议：\n',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TemplatePill(
                    icon: Icons.code_rounded,
                    label: '编码审查',
                    pal: pal,
                    cardFill: cardFill,
                    cardBorder: cardBorder,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【编码审查】请分工完成代码评审（正确性 / 边界条件 / 并发与安全隐患 / 性能），列出分级问题与修复补丁：\n',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TemplatePill(
                    icon: Icons.compare_arrows_rounded,
                    label: '独答对比',
                    pal: pal,
                    cardFill: cardFill,
                    cardBorder: cardBorder,
                    onTap: () => unawaited(
                      _createRoom(
                        initialText: '【独答对比】请各位模型先独立给出完整方案与关键依据，再由主控对比差异并收敛最优解：\n',
                        initialEach: true,
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // 4) Collaboration Rooms with Unit-03 Segmented Progress Bars
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  '协作群 (${rooms.length})',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.textPrimary),
                ),
                const Spacer(),
                Text(
                  '点按进入群聊看板',
                  style: TextStyle(fontSize: 11.8, color: pal.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (rooms.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
                decoration: BoxDecoration(
                  color: cardFill,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cardBorder, width: 0.9),
                ),
                child: Column(
                  children: [
                    Icon(Icons.hexagon_outlined, size: 32, color: pal.amber.withValues(alpha: 0.85)),
                    const SizedBox(height: 8),
                    Text(
                      '蜂巢待命中 · 暂无协作群',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: pal.textPrimary),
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
            else if (rooms.length == 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _HiveRoomCard(
                  room: rooms.first,
                  pal: pal,
                  cardFill: cardFill,
                  cardBorder: cardBorder,
                  onTap: () => _openRoom(rooms.first.id),
                ),
              )
            else
              for (int i = 0; i < rooms.length; i += 2)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _HiveRoomCard(
                          room: rooms[i],
                          pal: pal,
                          cardFill: cardFill,
                          cardBorder: cardBorder,
                          onTap: () => _openRoom(rooms[i].id),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: i + 1 < rooms.length
                            ? _HiveRoomCard(
                                room: rooms[i + 1],
                                pal: pal,
                                cardFill: cardFill,
                                cardBorder: cardBorder,
                                onTap: () => _openRoom(rooms[i + 1].id),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),

            // 5) Live Cross-Room Activity Stream (clean soft rounded editorial card)
            if (recentEvents.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '实时跨群动态',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.textPrimary),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cardFill,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cardBorder, width: 0.9),
                ),
                child: Column(
                  children: [
                    for (int i = 0; i < recentEvents.length; i++) ...[
                      if (i > 0) Divider(height: 14, color: pal.cardBorder),
                      InkWell(
                        onTap: recentEvents[i].room == null ? null : () => _openRoom(recentEvents[i].room!),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            EvaModelBrandIcon(
                              kind: model.cells[recentEvents[i].from]?.agent ?? recentEvents[i].from,
                              size: 22,
                              showBg: false,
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
                                      fontSize: 12.2,
                                      fontWeight: FontWeight.w600,
                                      color: pal.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    recentEvents[i].headline,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, height: 1.38, color: pal.textSecondary),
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

class _HiveActivityPulseStrip extends StatelessWidget {
  const _HiveActivityPulseStrip({
    required this.eventCount,
    required this.busyCount,
    required this.pal,
    required this.cardFill,
    required this.cardBorder,
  });

  final int eventCount;
  final int busyCount;
  final EvaHivePalette pal;
  final Color cardFill;
  final Color cardBorder;

  @override
  Widget build(BuildContext context) {
    const heights = [0.28, 0.42, 0.35, 0.65, 0.50, 0.82, 0.70, 0.45, 0.90, 0.60, 0.52, 0.78];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder, width: 0.8),
      ),
      child: Row(
        children: [
          Text(
            '最近 1 小时活跃脉冲',
            style: TextStyle(fontSize: 11.2, color: pal.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 18,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (int i = 0; i < heights.length; i++) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(
                      child: FractionallySizedBox(
                        heightFactor: (eventCount == 0 && busyCount == 0) ? 0.22 : heights[i],
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            color: i >= heights.length - 3 && busyCount > 0
                                ? pal.accent
                                : pal.amber.withValues(alpha: pal.isDark ? 0.72 : 0.65),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '$eventCount 条',
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 10.8,
              fontWeight: FontWeight.w700,
              color: pal.amber,
            ),
          ),
        ],
      ),
    );
  }
}

class _TemplatePill extends StatelessWidget {
  const _TemplatePill({
    required this.icon,
    required this.label,
    required this.pal,
    required this.cardFill,
    required this.cardBorder,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final EvaHivePalette pal;
  final Color cardFill;
  final Color cardBorder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: cardBorder, width: 0.85),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: pal.isDark ? pal.amber : pal.accent),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: pal.textPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HiveRoomCard extends StatelessWidget {
  const _HiveRoomCard({
    required this.room,
    required this.pal,
    required this.cardFill,
    required this.cardBorder,
    required this.onTap,
  });

  final HiveRoom room;
  final EvaHivePalette pal;
  final Color cardFill;
  final Color cardBorder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tasks = room.view.tasks.values.toList();
    final seats = room.view.seats.values.toList();
    final lastSay = room.view.records.reversed.where((r) => (r.say ?? '').trim().isNotEmpty).firstOrNull?.say?.trim();
    final hasQuestion = room.question != null;
    final stateColor = hasQuestion
        ? pal.nervRed
        : room.finished
        ? pal.nervGreen
        : pal.amber;

    return RepaintBoundary(
      child: Material(
        color: cardFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(
            color: hasQuestion ? pal.nervRed.withValues(alpha: 0.55) : cardBorder,
            width: hasQuestion ? 1.1 : 0.9,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: seats.isEmpty ? 24 : (22 + (seats.length.clamp(1, 4) - 1) * 14).toDouble(),
                      height: 24,
                      child: Stack(
                        children: [
                          if (seats.isEmpty)
                            EvaModelBrandIcon(kind: 'dsh', size: 22, showBg: false, isDark: pal.isDark)
                          else
                            for (int i = 0; i < seats.length.clamp(0, 4); i++)
                              Positioned(
                                left: i * 14.0,
                                child: EvaModelBrandIcon(
                                  kind: seats[i].agent,
                                  size: 22,
                                  showBg: false,
                                  isDark: pal.isDark,
                                ),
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
                            style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w700, color: pal.textPrimary),
                          ),
                          Text(
                            '${seats.length} 个作战席位${tasks.isNotEmpty ? ' · 完成 ${room.done}/${tasks.length}' : ''}',
                            style: TextStyle(fontSize: 11.4, color: pal.textMuted),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: stateColor.withValues(alpha: pal.isDark ? 0.18 : 0.10),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        hasQuestion
                            ? '待拍板'
                            : room.view.paused
                            ? '已暂停'
                            : room.finished
                            ? '已完成'
                            : '协作中',
                        style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: stateColor),
                      ),
                    ),
                  ],
                ),
                if (tasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  EvaSegmentedProgress(tasks: tasks, pal: pal, height: 6),
                ],
                if (lastSay != null && lastSay.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    lastSay,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.2, height: 1.4, color: pal.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
