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
import 'eva_telemetry_widgets.dart';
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
          padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 28),
          children: [
            // 1:1 Hard Sci-Fi `02 NERV 指挥部` header matching `eva-scifi-hive-and-final-deck.jpg` Phone 1
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  '02',
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 44,
                    fontWeight: FontWeight.w900,
                    height: 1.02,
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
                              tokens.hiveTitle(standard: eva.isStandard),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 25,
                                fontWeight: FontWeight.w900,
                                color: pal.textPrimary,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          EvaHazardStripe(width: 24, height: 8.5, color: tokens.accentPrimary),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'MAGI SYSTEM // ${agentCells.length} 节点 · $busyCount 协作中 · AGY 硬锁 1 路',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: pal.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpenDrawer,
                  child: Tooltip(
                    message: '打开指挥抽屉与设置',
                    child: SizedBox(
                      width: 44,
                      height: 44,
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
            const SizedBox(height: 10),
            // Full-width octagonal glowing crimson `+ 新建群` command button
            EvaOctagonalFrame(
              chamfer: 8,
              glow: isDark,
              borderColor: tokens.accentPrimary,
              fillColor: tokens.accentPrimary.withValues(alpha: isDark ? 0.16 : 0.08),
              padding: const EdgeInsets.symmetric(vertical: 10),
              onTap: () => unawaited(_createRoom()),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_rounded, size: 18, color: isDark ? const Color(0xFFFF7A6B) : tokens.accentPrimary),
                  const SizedBox(width: 6),
                  Text(
                    '新建群',
                    style: TextStyle(
                      fontFamily: 'EvaMatisse',
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.0,
                      color: isDark ? const Color(0xFFFFE4E0) : tokens.accentPrimary,
                    ),
                  ),
                ],
              ),
            ),

            // 1) First-screen Priority: Sci-Fi Octagonal Hazard Pending Decisions Banner
            if (pendingRooms.isNotEmpty) ...[
              const SizedBox(height: 12),
              EvaOctagonalFrame(
                chamfer: 9,
                borderColor: pal.nervRed,
                fillColor: pal.nervRed.withValues(alpha: isDark ? 0.14 : 0.07),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EvaHazardStripe(width: 24, height: 9, color: pal.nervRed),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'ALERT // 待你拍板 (${pendingRooms.length})',
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.6,
                              color: pal.nervRed,
                            ),
                          ),
                        ),
                        EvaHazardStripe(width: 24, height: 9, color: pal.nervRed),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final room in pendingRooms)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          onTap: () => _openRoom(room.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              border: Border.all(color: pal.nervRed.withValues(alpha: 0.40), width: 0.8),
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
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: pal.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        room.question?.title ?? '有决策正在等待你回复',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11.8, color: pal.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  color: pal.nervRed,
                                  child: const Text(
                                    '拍板',
                                    style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w900, color: Colors.white),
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

            // 2) Sci-Fi MAGI Octagonal Tactical Radar & Hexagonal Topology Viewport
            const SizedBox(height: 12),
            EvaOctagonalFrame(
              chamfer: 10,
              borderColor: busyCount > 0 ? pal.amber : tokens.accentPrimary.withValues(alpha: 0.65),
              fillColor: isDark ? const Color(0xFF0E1118) : tokens.surface,
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                        'MAGI SYSTEM // 01·02·03',
                        style: TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 12.2,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.0,
                          color: isDark ? pal.amber : tokens.accentPrimary,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => setState(() => _canvasExpanded = !_canvasExpanded),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _canvasExpanded ? '收起雷达' : '展开雷达',
                                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: pal.textMuted),
                              ),
                              Icon(
                                _canvasExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                                size: 15,
                                color: pal.textMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_canvasExpanded) ...[
                    const SizedBox(height: 6),
                    EvaAnimatedRadarBackdrop(
                      enableMotion: eva.effectiveEnableMotion,
                      isDark: isDark,
                      child: EvaHiveHexCanvas(
                        model: model,
                        pal: pal,
                        selectedCellId: _selectedCellId,
                        enableMotion: eva.effectiveEnableMotion,
                        onTapCell: (cell) => _onTapCell(cell, model),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // 3) 3-Column Hard Sci-Fi Octagonal Template Cards matching `eva-scifi-hive-and-final-deck.jpg`
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _TemplatePill(
                    icon: Icons.architecture_rounded,
                    label: '方案评审',
                    pal: pal,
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

            // 4) Adaptive Collaboration Rooms with Segmented Progress
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  '协作群 (${rooms.length})',
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    color: pal.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  '点按进入群聊看板',
                  style: TextStyle(fontFamily: 'EvaMatisse', fontSize: 12, color: pal.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (rooms.isEmpty)
              EvaOctagonalFrame(
                chamfer: 9,
                glow: isDark,
                borderColor: isDark ? pal.amber.withValues(alpha: 0.55) : tokens.hairline,
                fillColor: isDark ? const Color(0xFF0E1118) : tokens.surface,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
                child: Column(
                  children: [
                    Icon(Icons.hexagon_outlined, size: 34, color: pal.amber.withValues(alpha: 0.85)),
                    const SizedBox(height: 8),
                    Text(
                      'MAGI 蜂巢待命中 · 暂无协作群',
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: pal.textPrimary,
                      ),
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

            // 5) Live Cross-Room Activity Stream (crisp angular octagonal card, ZERO bubbly glass)
            if (recentEvents.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '实时跨群动态',
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 15.5,
                  fontWeight: FontWeight.w900,
                  color: pal.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              EvaOctagonalFrame(
                chamfer: 8,
                borderColor: isDark ? pal.amber.withValues(alpha: 0.42) : tokens.hairline,
                fillColor: isDark ? const Color(0xFF0E1118) : tokens.surface,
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
    return EvaOctagonalFrame(
      chamfer: 8,
      glow: pal.isDark,
      borderColor: pal.isDark ? pal.amber.withValues(alpha: 0.78) : pal.accent.withValues(alpha: 0.55),
      fillColor: pal.isDark ? const Color(0xFF0E1118) : pal.cardBg,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: pal.isDark ? pal.amber : pal.accent),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'EvaMatisse',
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              color: pal.textPrimary,
            ),
          ),
        ],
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
    final stateColor = hasQuestion
        ? pal.nervRed
        : room.finished
        ? pal.nervGreen
        : pal.amber;
    final doneFraction = tasks.isEmpty ? (room.finished ? 1.0 : 0.35) : (room.done / tasks.length).clamp(0.0, 1.0);
    final pctInt = (doneFraction * 100).round();

    return RepaintBoundary(
      child: EvaOctagonalFrame(
        chamfer: 8,
        borderColor: stateColor,
        fillColor: pal.isDark ? const Color(0xFF0E1118) : pal.cardBg,
        padding: const EdgeInsets.all(13),
        onTap: onTap,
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
                        style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: pal.textPrimary),
                      ),
                      Text(
                        '${seats.length} 个作战席位${tasks.isNotEmpty ? ' · 完成 ${room.done}/${tasks.length}' : ''}',
                        style: TextStyle(fontSize: 11.2, color: pal.textMuted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: stateColor.withValues(alpha: pal.isDark ? 0.22 : 0.11),
                    border: Border.all(color: stateColor.withValues(alpha: 0.55), width: 0.8),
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
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: stateColor,
                    ),
                  ),
                ),
              ],
            ),
            if (tasks.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: EvaSlantedEnergyBar(fraction: doneFraction, segments: 10, height: 14)),
                  const SizedBox(width: 8),
                  Text(
                    '$pctInt%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: stateColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
            if (lastSay != null && lastSay.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                lastSay,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.38, color: pal.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
