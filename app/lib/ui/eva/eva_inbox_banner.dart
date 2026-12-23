import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/drawer_view_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/sessions_state.dart';
import 'eva_theme.dart';

/// Compact liquid-glass action pill shared by EVA chat & external agent toolbars
/// (diff preview, mid-thread handoff, queue/steer send, memory recall, /compact).
class EvaActionPill extends StatelessWidget {
  const EvaActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: isDark ? 0.52 : 0.36), width: 0.9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: accent),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// T3-style unified Agent Inbox filter bar + Paseo-style global Pending Approvals
/// quick-jump banner inside [SessionsDrawer] when EVA UI mode is active.
class EvaInboxBanner extends ConsumerWidget {
  const EvaInboxBanner({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final eva = ref.watch(evaUiProvider);
    if (!eva.isEva) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final scope = ref.watch(drawerScopeProvider);
    final filter = ref.watch(drawerFilterProvider);
    final activeExternal = ref.watch(activeAgentBackendProvider);
    final dshSessions = scope?.sessions ?? ref.watch(sessionsProvider).value ?? const <SessionSummary>[];
    final pendingMap = scope?.readOnly == true ? const <String, PendingKind>{} : ref.watch(pendingInteractionsProvider);
    final hiveRooms = ref.watch(hiveProvider.select((m) => m.rooms));
    final hivePendingCount = hiveRooms.where((r) => r.question != null).length;

    // Only poll live external agent status while drawer is visible (TickerMode enabled).
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];
    final pendingLiveAgents = liveAgents.where((s) => s.status == 'requires-action').toList();
    final runningLiveAgents = liveAgents.where((s) => s.status == 'running').length;

    final runningDsh = dshSessions.where((s) => s.running).length;
    final totalRunning = runningDsh + runningLiveAgents;
    final totalPending = pendingMap.length + pendingLiveAgents.length + hivePendingCount;

    final titlesById = <String, String>{
      for (final s in dshSessions)
        s.sessionId: (s.title?.trim().isNotEmpty == true ? s.title!.trim() : '未命名对话'),
    };

    void selectFilter(DrawerFilter next) {
      Feel.tick();
      if (activeExternal != null) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      }
      ref.read(drawerFilterProvider.notifier).set(next);
    }

    void openDshSession(String sessionId) {
      Feel.tick();
      if (activeExternal != null) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      }
      ref.read(currentSessionProvider.notifier).select(sessionId);
      ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
      onClose();
    }

    void openExternalBackend(String backendId) {
      Feel.tick();
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(backendId));
      ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
      onClose();
    }

    void openHive() {
      Feel.tick();
      ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
      onClose();
    }

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (totalPending > 0) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  color: tokens.semanticWarning.withValues(alpha: isDark ? 0.16 : 0.10),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: tokens.semanticWarning.withValues(alpha: isDark ? 0.48 : 0.34),
                    width: 0.9,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.gavel_rounded, size: 15, color: tokens.semanticWarning),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '全局待拍板 $totalPending 项',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 6,
                        children: [
                          for (final entry in pendingMap.entries.take(3))
                            EvaActionPill(
                              icon: entry.value == PendingKind.approval
                                  ? Icons.verified_user_outlined
                                  : Icons.help_outline_rounded,
                              label: '${entry.value.label} · ${_shortTitle(titlesById[entry.key] ?? '会话')}',
                              accent: tokens.semanticWarning,
                              onTap: () => openDshSession(entry.key),
                            ),
                          for (final agent in pendingLiveAgents.take(2))
                            EvaActionPill(
                              icon: Icons.smart_toy_outlined,
                              label: '${_shortTitle(agent.title?.isNotEmpty == true ? agent.title! : agent.backendId)} · 待批',
                              accent: tokens.semanticDanger,
                              onTap: () => openExternalBackend(agent.backendId),
                            ),
                          if (hivePendingCount > 0)
                            EvaActionPill(
                              icon: Icons.hive_rounded,
                              label: '蜂巢待拍板 ($hivePendingCount)',
                              accent: tokens.accentPrimary,
                              onTap: openHive,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  _InboxChip(
                    tokens: tokens,
                    label: '全部',
                    selected: activeExternal == null && filter == DrawerFilter.all,
                    onTap: () => selectFilter(DrawerFilter.all),
                  ),
                  _InboxChip(
                    tokens: tokens,
                    label: totalRunning > 0 ? '运行中 $totalRunning' : '运行中',
                    selected: activeExternal == null && filter == DrawerFilter.running,
                    highlight: totalRunning > 0,
                    onTap: () => selectFilter(DrawerFilter.running),
                  ),
                  _InboxChip(
                    tokens: tokens,
                    label: totalPending > 0 ? '待拍板 $totalPending' : '待拍板',
                    selected: activeExternal == null && filter == DrawerFilter.pending,
                    highlight: totalPending > 0,
                    onTap: () => selectFilter(DrawerFilter.pending),
                  ),
                  _InboxChip(
                    tokens: tokens,
                    label: hiveRooms.isNotEmpty ? '蜂巢 ${hiveRooms.length}' : '蜂巢',
                    selected: false,
                    highlight: hivePendingCount > 0,
                    onTap: openHive,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _shortTitle(String raw) {
  final t = raw.trim();
  return t.length <= 10 ? t : '${t.substring(0, 10)}…';
}

class _InboxChip extends StatelessWidget {
  const _InboxChip({
    required this.tokens,
    required this.label,
    required this.selected,
    required this.onTap,
    this.highlight = false,
  });

  final EvaThemeTokens tokens;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Colors.white
        : highlight
        ? tokens.accentPrimary
        : tokens.textSecondary;
    final bg = selected
        ? tokens.accentPrimary
        : highlight
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.10)
        : tokens.glassFill;
    final border = selected
        ? tokens.accentPrimary
        : highlight
        ? tokens.accentPrimary.withValues(alpha: 0.42)
        : tokens.hairline;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border, width: 0.8),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected || highlight ? FontWeight.w700 : FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
