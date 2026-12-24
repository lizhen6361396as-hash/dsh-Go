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

/// Museum-grade EVA Dual-Mode Home matching Phone 1 (`NERV COMMAND`) & Phone 2 (`NERV ARCHIVE`)
/// of `eva-true-nerv-design-system.jpg` pixel for pixel, powered by real Velon 2K glowing MAGI
/// console plates + live 120Hz sci-fi animations (0 FPS idle/backgrounded).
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

/// Dark Mode: `NERV COMMAND` Matte Obsidian Console matching `_ref_phone1_zoom.jpg` pixel for pixel,
/// powered by Velon 2K glowing CRT MAGI plates + live 120Hz radar/terrain scanlines.
/// Ends flush at `| 记忆库 | 风控守护 | 设置` with NO redundant bottom tab bar.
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    // Match `_ref_phone1_zoom.jpg`: full luminous 9-segment amber->crimson gradient glow (8/9 ready, 9/9 active)!
    final agyRatio = runningAgy <= 0 ? 0.89 : (runningAgy >= 2 ? 1.0 : 0.92);
    final motion = eva.effectiveEnableMotion;

    return ColoredBox(
      color: const Color(0xFF07080B),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, bottomPad > 0 ? bottomPad + 6 : 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1) Header matching `_ref_phone1_zoom.jpg`: `NERV // 02×00` + `指令终端 ////` + 3 crisp hex icons
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  themeMode == ThemeMode.system ? 'NERV // 02×00 · AUTO' : 'NERV // 02×00',
                                  style: const TextStyle(
                                    fontFamily: 'EvaMatisse',
                                    fontSize: 12.8,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.8,
                                    color: Color(0xFFD9DCE4),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Text(
                                      '指令终端',
                                      style: TextStyle(
                                        fontFamily: 'EvaMatisse',
                                        fontSize: 36,
                                        fontWeight: FontWeight.w900,
                                        height: 1.02,
                                        letterSpacing: 0.3,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    EvaHazardStripe(width: 22, height: 22, color: tokens.accentPrimary),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          EvaHexIconButton(
                            icon: Icons.light_mode_outlined,
                            color: Colors.white.withValues(alpha: 0.88),
                            borderColor: Colors.white.withValues(alpha: 0.45),
                            size: 34,
                            tooltip: themeTooltip,
                            onTap: onToggleTheme,
                          ),
                          const SizedBox(width: 6),
                          EvaHexIconButton(
                            icon: Icons.tune_rounded,
                            color: Colors.white.withValues(alpha: 0.88),
                            borderColor: Colors.white.withValues(alpha: 0.45),
                            size: 34,
                            tooltip: '指挥抽屉与设置',
                            onTap: onOpenDrawer,
                          ),
                          const SizedBox(width: 6),
                          EvaHexIconButton(
                            icon: Icons.search_rounded,
                            color: Colors.white.withValues(alpha: 0.88),
                            borderColor: Colors.white.withValues(alpha: 0.45),
                            size: 34,
                            tooltip: '搜索单聊',
                            onTap: onOpenSearch,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Divider(height: 1, thickness: 0.7, color: Colors.white.withValues(alpha: 0.14)),
                      const SizedBox(height: 12),

                      // 2) Panel 1: Velon 2K Glowing 3D Wireframe Terrain + Live 120Hz Radar Scan-Beam + Live Telemetry
                      EvaAnimatedTerrainPanel(
                        syncLabel: connected ? 'SYNC 98.4% // 神经同步波形' : 'SYNC WAIT // 点击启动本机核心',
                        online: connected,
                        enableMotion: motion,
                        height: 152,
                        onTap: onOpenEngine,
                      ),
                      const SizedBox(height: 12),

                      // 3) Panel 2: Octagonal Glowing CRT Frame + Live Shimmering 9-Segment Energy Bar
                      EvaAnimatedEnergyPanel(
                        title: 'AGY $runningAgy/2 · 并发安全',
                        tag: 'CLASH GUARD',
                        fraction: agyRatio,
                        borderColor: tokens.accentSecondary,
                        enableMotion: motion,
                        onTap: onOpenGuard,
                      ),
                      const SizedBox(height: 12),

                      // 4) Panel 3: Velon 2K Glowing MAGI 4-Hex Core + 3 Signal Bars + Live Breathing Pulse
                      EvaAnimatedTriadPanel(
                        title: hivePending > 0 ? 'NERV 指挥部 · $hivePending 项待拍板' : 'NERV 指挥部 · MAGI 蜂巢待命',
                        alert: hivePending > 0,
                        enableMotion: motion,
                        height: 144,
                        onTap: onOpenHive,
                      ),
                      const SizedBox(height: 14),

                      // 5) Crisp Numbered Octagonal Entry 01 & 02 matching `_ref_phone1_zoom.jpg`
                      _DarkCommandEntryTile(
                        number: '01',
                        title: '终端对话',
                        subtitle: totalSingleChats > 0 ? '与指挥系统进行对话 · 共 $totalSingleChats 条单聊' : '与指挥系统进行对话',
                        numberColor: tokens.accentPrimary,
                        tokens: tokens,
                        onTap: onOpenChats,
                      ),
                      const SizedBox(height: 11),
                      _DarkCommandEntryTile(
                        number: '02',
                        title: '作战核心',
                        subtitle: '$coresCount 路作战核心 · 查看作战状态与方案',
                        numberColor: const Color(0xFFE6E8EE),
                        tokens: tokens,
                        onTap: onOpenCores,
                      ),
                    ],
                  ),

                  // 6) Flush Bottom Micro-Rail directly above Android gesture bar (ZERO redundant tab dock!)
                  Column(
                    children: [
                      const SizedBox(height: 12),
                      Divider(height: 1, thickness: 0.7, color: Colors.white.withValues(alpha: 0.14)),
                      const SizedBox(height: 8),
                      EvaHomeMicroRail(
                        tokens: tokens,
                        showRedLeftBar: true,
                        onMemory: onOpenMemory,
                        onGuard: onOpenGuard,
                        onSettings: onOpenDrawer,
                      ),
                    ],
                  ),
                ],
              ),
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
    return EvaOctagonalFrame(
      chamfer: 8,
      borderColor: Colors.white.withValues(alpha: 0.22),
      fillColor: const Color(0xFF0E1118),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      onTap: onTap,
      child: Row(
        children: [
          Text(
            number,
            style: TextStyle(
              fontFamily: 'EvaMatisse',
              fontSize: 46,
              fontWeight: FontWeight.w900,
              height: 1.02,
              letterSpacing: -0.8,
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
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.3,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 12.6,
                    fontWeight: FontWeight.w700,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 22, color: numberColor),
        ],
      ),
    );
  }
}
