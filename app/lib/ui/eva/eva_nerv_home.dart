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
import 'eva_agent_switch_page.dart';
import 'eva_cadillac_cockpit.dart';
import 'eva_memory_page.dart';
import 'eva_nerv_home_light.dart';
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
      return EvaCadillacCockpit(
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
        onOpenHive: onOpenHive,
        onOpenCores: () => _push(context, EvaAgentSwitchPage(onOpenDrawer: onOpenDrawer)),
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
      onOpenCores: () => _push(context, EvaAgentSwitchPage(onOpenDrawer: onOpenDrawer)),
      onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
      onOpenMemory: () => _push(context, const EvaMemoryPage()),
    );
  }
}
