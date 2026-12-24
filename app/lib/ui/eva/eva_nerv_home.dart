import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession;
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
import '../theme/motion.dart';
import 'eva_agent_switch_page.dart';
import 'eva_cadillac_cockpit.dart';
import 'eva_memory_page.dart';
import 'eva_nerv_home_light.dart';
import 'eva_theme.dart';

/// Dual-State EVA Home (`画廊态 ARCHIVE` ⇄ `座舱态 COCKPIT`):
/// - Both states provide 100% identical functional entries (`01 終端對話`, `02 作戰核心`,
///   `03 NERV 指揮部`, live Engine Sync + AGY Clash telemetry, `記憶庫 · 風控守護 · 設置`).
/// - Top-left 1-tap switches directly between the two visual states with a silky 420ms transition.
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
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
  }

  /// Direct 1-tap toggle between White Gallery (`ThemeMode.light`) and Dark Cockpit (`ThemeMode.dark`).
  void _toggleVisualState(WidgetRef ref, bool currentlyDark) {
    Feel.tick();
    final next = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    unawaited(ref.read(settingsProvider.notifier).setThemeMode(next));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eva = ref.watch(evaUiProvider);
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
    final coresCount = 1 + knownAgents.length;

    final Widget screen = isDark
        ? EvaCadillacCockpit(
            key: const ValueKey('eva-home-cockpit'),
            eva: eva,
            tokens: tokens,
            connected: connected,
            totalSingleChats: totalSingleChats,
            coresCount: coresCount,
            runningAgy: runningAgy,
            hivePending: hivePending,
            onToggleState: () => _toggleVisualState(ref, true),
            onOpenDrawer: onOpenDrawer,
            onOpenChats: onOpenChats,
            onOpenHive: onOpenHive,
            onOpenCores: () => _push(context, EvaAgentSwitchPage(onOpenDrawer: onOpenDrawer)),
            onOpenEngine: () => _push(context, const EngineScreen()),
            onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
            onOpenMemory: () => _push(context, const EvaMemoryPage()),
          )
        : EvaNervArchiveLightHome(
            key: const ValueKey('eva-home-archive'),
            eva: eva,
            tokens: tokens,
            connected: connected,
            totalSingleChats: totalSingleChats,
            coresCount: coresCount,
            runningAgy: runningAgy,
            hivePending: hivePending,
            onToggleState: () => _toggleVisualState(ref, false),
            onOpenDrawer: onOpenDrawer,
            onOpenChats: onOpenChats,
            onOpenSearch: onOpenSearch,
            onOpenHive: onOpenHive,
            onOpenCores: () => _push(context, EvaAgentSwitchPage(onOpenDrawer: onOpenDrawer)),
            onOpenEngine: () => _push(context, const EngineScreen()),
            onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
            onOpenMemory: () => _push(context, const EvaMemoryPage()),
          );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      switchInCurve: AppMotion.glide,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: screen,
    );
  }
}
