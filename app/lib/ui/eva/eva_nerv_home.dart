import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../engine/engine_screen.dart';
import '../settings/antigravity_risk_guard_page.dart';
import 'eva_combat_cores_sheet.dart';
import 'eva_console_widgets.dart';
import 'eva_memory_page.dart';
import 'eva_nerv_home_light.dart';
import 'eva_telemetry_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Museum-grade EVA Dual-Mode Home matching `eva-true-nerv-design-system.jpg`:
/// - Dark Mode (`isDark == true`): `NERV COMMAND` obsidian console with paired dark artwork,
///   3 authentic MAGI Console widgets (3D Wireframe Terrain, Slanted AGY Energy Bar, MAGI 3-Hex Core),
///   numbered `01 终端对话` / `02 作战核心`, and `记忆库 | 风控守护 | 设置` rail.
/// - Light Mode (`isDark == false`): `NERV ARCHIVE` archival gallery white editorial with paired
///   luminous white-gold dual-pilot artwork, stark vermilion `01 终端对话` hero block, Swiss hairline
///   2-column `02 作战核心` | `03 NERV 指挥部`, and `//// 记忆库 · 风控守护 · 设置`.
/// Automatically follows Android system Light/Dark (`ThemeMode.system`) or manual override.
class EvaNervHomeScreen extends ConsumerWidget {
  const EvaNervHomeScreen({
    super.key,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
  });

  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;

  void _push(BuildContext context, Widget page) {
    Feel.tick();
    unawaited(Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => page)));
  }

  void _cycleThemeMode(WidgetRef ref, bool currentlyDark) {
    Feel.tick();
    final settingsCtrl = ref.read(settingsProvider.notifier);
    final current = ref.read(settingsProvider).themeMode;
    // Toggle cleanly between opposite mode and system-follow
    final next = switch (current) {
      ThemeMode.system => currentlyDark ? ThemeMode.light : ThemeMode.dark,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    unawaited(settingsCtrl.setThemeMode(next));
  }

  String _themeTooltip(ThemeMode mode) => switch (mode) {
    ThemeMode.system => '外观：跟随系统（点击切换）',
    ThemeMode.light => '外观：浅色 ARCHIVE（点击切深色）',
    ThemeMode.dark => '外观：深色 COMMAND（点击跟随系统）',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eva = ref.watch(evaUiProvider);
    final settings = ref.watch(settingsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final connected = ref.watch(activeConnectionProvider).value != null;
    final sessionsCount = ref.watch(sessionsProvider).value?.where((s) => s.parentSessionId == null).length ?? 0;
    final cachedCount = ref.watch(evaCachedAgentSessionsProvider).value?.length ?? 0;
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? (ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[])
        : const <AgentLiveSession>[];
    final knownAgents = ref.watch(knownAgentsProvider);
    final hiveModel = ref.watch(hiveProvider);

    final totalSingleChats = sessionsCount + cachedCount + liveAgents.length;
    final runningAgy = liveAgents.where((a) => a.backendId == 'acp:agy' && a.status == 'running').length;
    final hivePending = hiveModel.rooms.where((r) => r.question != null).length;
    final hiveActiveNodes = hiveModel.cells.values.where((c) => !c.isYou && c.busy).length;

    if (isDark) {
      return _NervCommandDarkHome(
        eva: eva,
        tokens: tokens,
        themeMode: settings.themeMode,
        connected: connected,
        totalSingleChats: totalSingleChats,
        coresCount: 1 + knownAgents.length,
        runningAgy: runningAgy,
        hivePending: hivePending,
        hiveActiveNodes: hiveActiveNodes,
        themeTooltip: _themeTooltip(settings.themeMode),
        onToggleTheme: () => _cycleThemeMode(ref, true),
        onOpenDrawer: onOpenDrawer,
        onOpenChats: onOpenChats,
        onOpenSearch: onOpenSearch,
        onOpenHive: onOpenHive,
        onOpenCores: () => unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens)),
        onOpenEngine: () => _push(context, const EngineScreen()),
        onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
        onOpenMemory: () => _push(context, const EvaMemoryPage()),
      );
    }

    return EvaNervArchiveLightHome(
      eva: eva,
      tokens: tokens,
      themeMode: settings.themeMode,
      connected: connected,
      totalSingleChats: totalSingleChats,
      coresCount: 1 + knownAgents.length,
      hivePending: hivePending,
      themeTooltip: _themeTooltip(settings.themeMode),
      onToggleTheme: () => _cycleThemeMode(ref, false),
      onOpenDrawer: onOpenDrawer,
      onOpenChats: onOpenChats,
      onOpenSearch: onOpenSearch,
      onOpenHive: onOpenHive,
      onOpenCores: () => unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens)),
      onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
      onOpenMemory: () => _push(context, const EvaMemoryPage()),
    );
  }
}

/// Dark Mode: `NERV COMMAND` Obsidian Tactical Console with paired dark artwork & 3 MAGI widgets.
class _NervCommandDarkHome extends StatelessWidget {
  const _NervCommandDarkHome({
    required this.eva,
    required this.tokens,
    required this.themeMode,
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.runningAgy,
    required this.hivePending,
    required this.hiveActiveNodes,
    required this.themeTooltip,
    required this.onToggleTheme,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
    required this.onOpenCores,
    required this.onOpenEngine,
    required this.onOpenGuard,
    required this.onOpenMemory,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final ThemeMode themeMode;
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int runningAgy;
  final int hivePending;
  final int hiveActiveNodes;
  final String themeTooltip;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;
  final VoidCallback onOpenCores;
  final VoidCallback onOpenEngine;
  final VoidCallback onOpenGuard;
  final VoidCallback onOpenMemory;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final agyRatio = runningAgy <= 0 ? 0.50 : (runningAgy / 2.0).clamp(0.50, 1.0);
    final safeCells = connected ? (runningAgy >= 2 ? 4 : 6) : 3;
    final warnCells = connected ? (runningAgy >= 2 ? 2 : 0) : 3;
    final (heroImg, heroAlign) = evaHeroBannerProvider(eva, isDark: true, cacheWidth: 1080);

    return ColoredBox(
      color: tokens.canvasBg,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top Dark Command Hero: zero-clip obsidian eclipse artwork + header cleanly above heads
                    SizedBox(
                      height: topPad + (eva.effectiveShowScene ? 260.0 : 84.0),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (eva.effectiveShowScene)
                            Image(
                              image: heroImg,
                              fit: BoxFit.cover,
                              alignment: heroAlign,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                            ),
                          if (eva.effectiveShowScene)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    tokens.canvasBg.withValues(alpha: 0.88),
                                    Colors.transparent,
                                    tokens.canvasBg.withValues(alpha: 0.42),
                                    tokens.canvasBg,
                                  ],
                                  stops: const [0.0, 0.28, 0.78, 1.0],
                                ),
                              ),
                            ),
                          Positioned(
                            left: 16,
                            right: 16,
                            top: topPad + 8,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        themeMode == ThemeMode.system ? 'NERV // 02×00 · AUTO' : 'NERV // 02×00',
                                        style: TextStyle(
                                          fontSize: 10.2,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.4,
                                          color: tokens.accentSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Row(
                                        children: [
                                          Text(
                                            '指令终端',
                                            style: TextStyle(
                                              fontFamily: 'EvaMatisse',
                                              fontSize: 24,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.4,
                                              height: 1.08,
                                              color: tokens.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          EvaHazardStripe(width: 26, height: 9.5, color: tokens.accentPrimary),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                EvaHexIconButton(
                                  icon: Icons.light_mode_outlined,
                                  color: tokens.accentSecondary,
                                  borderColor: tokens.accentSecondary.withValues(alpha: 0.65),
                                  fillColor: tokens.canvasBg.withValues(alpha: 0.80),
                                  size: 31,
                                  tooltip: themeTooltip,
                                  onTap: onToggleTheme,
                                ),
                                const SizedBox(width: 6),
                                EvaHexIconButton(
                                  icon: Icons.search_rounded,
                                  color: tokens.textPrimary,
                                  borderColor: Colors.white.withValues(alpha: 0.28),
                                  fillColor: tokens.canvasBg.withValues(alpha: 0.80),
                                  size: 31,
                                  tooltip: '搜索单聊',
                                  onTap: onOpenSearch,
                                ),
                              ],
                            ),
                          ),
                          // 3 signature glowing amber hexagonal quick triggers along lower fade edge
                          if (eva.effectiveShowScene)
                            Positioned(
                              left: 24,
                              right: 24,
                              bottom: 4,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  EvaHexIconButton(
                                    icon: Icons.chat_bubble_outline_rounded,
                                    color: tokens.accentSecondary,
                                    borderColor: tokens.accentSecondary,
                                    fillColor: const Color(0xFF10131C).withValues(alpha: 0.88),
                                    size: 38,
                                    tooltip: '01 终端对话',
                                    onTap: onOpenChats,
                                  ),
                                  EvaHexIconButton(
                                    icon: Icons.hub_outlined,
                                    color: tokens.accentSecondary,
                                    borderColor: tokens.accentSecondary,
                                    fillColor: const Color(0xFF10131C).withValues(alpha: 0.88),
                                    size: 38,
                                    tooltip: '02 作战核心',
                                    onTap: onOpenCores,
                                  ),
                                  EvaHexIconButton(
                                    icon: Icons.tune_rounded,
                                    color: tokens.accentSecondary,
                                    borderColor: tokens.accentSecondary,
                                    fillColor: const Color(0xFF10131C).withValues(alpha: 0.88),
                                    size: 38,
                                    tooltip: '系统抽屉与设置',
                                    onTap: onOpenDrawer,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),

                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                      child: Column(
                        children: [
                          EvaWireframeTerrainMonitor(
                            syncLabel: connected ? 'SYNC 98.4% // 神经同步波形' : 'SYNC WAIT // 点击启动本机核心',
                            online: connected,
                            height: 66,
                            onTap: onOpenEngine,
                          ),
                          const SizedBox(height: 8),
                          EvaOctagonalFrame(
                            borderColor: tokens.accentSecondary,
                            fillColor: const Color(0xFF0E1118),
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                            onTap: onOpenGuard,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      'AGY $runningAgy/2 · 并发安全',
                                      style: TextStyle(
                                        fontSize: 11.2,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                        color: tokens.textPrimary,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      'GUARD 6/6 >',
                                      style: TextStyle(
                                        fontSize: 9.2,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.0,
                                        color: tokens.accentSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                Row(
                                  children: [
                                    Expanded(child: EvaSlantedEnergyBar(fraction: agyRatio, segments: 9, height: 22)),
                                    const SizedBox(width: 10),
                                    EvaSixCellGuardMatrix(activeCells: safeCells, warnCells: warnCells),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          EvaOctagonalFrame(
                            borderColor: hivePending > 0 ? tokens.accentPrimary : tokens.accentSecondary,
                            fillColor: const Color(0xFF0E1118),
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                            onTap: onOpenHive,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      hivePending > 0 ? 'MAGI · NERV 指挥部 ($hivePending 待拍板)' : 'MAGI · NERV 指挥部',
                                      style: TextStyle(
                                        fontSize: 11.2,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: hivePending > 0 ? const Color(0xFFFF6B5E) : tokens.textPrimary,
                                      ),
                                    ),
                                    const Spacer(),
                                    Icon(Icons.chevron_right_rounded, size: 16, color: tokens.accentSecondary),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                EvaMagiTriadHexWidget(activeNodes: hiveActiveNodes, pendingCount: hivePending, height: 42),
                              ],
                            ),
                          ),
                          const SizedBox(height: 9),
                          _DarkCommandEntryTile(
                            number: '01',
                            title: '终端对话',
                            subtitle: totalSingleChats > 0 ? '全部作战核心单聊 · 共 $totalSingleChats 条会话' : '开启与作战核心的单聊对话',
                            numberColor: tokens.accentPrimary,
                            tokens: tokens,
                            onTap: onOpenChats,
                          ),
                          const SizedBox(height: 7),
                          _DarkCommandEntryTile(
                            number: '02',
                            title: '作战核心',
                            subtitle: '当前可用 $coresCount 路核心 · DeepSeek / AGY / Claude / Codex / OpenCode',
                            numberColor: tokens.textPrimary,
                            tokens: tokens,
                            onTap: onOpenCores,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: EvaHomeMicroRail(
                    tokens: tokens,
                    onMemory: onOpenMemory,
                    onGuard: onOpenGuard,
                    onSettings: onOpenDrawer,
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

class _DarkCommandEntryTile extends StatelessWidget {
  const _DarkCommandEntryTile({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.numberColor,
    required this.tokens,
    required this.onTap,
  });

  final String number;
  final String title;
  final String subtitle;
  final Color numberColor;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: tokens.surface.withValues(alpha: 0.88),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: tokens.hairline, width: 0.7),
              bottom: BorderSide(color: tokens.hairline, width: 0.7),
              left: BorderSide(color: numberColor, width: 2.5),
            ),
          ),
          child: Row(
            children: [
              Text(
                number,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  height: 0.92,
                  color: numberColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.4, color: tokens.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: numberColor),
            ],
          ),
        ),
      ),
    );
  }
}
