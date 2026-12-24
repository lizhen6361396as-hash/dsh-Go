import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession, SessionSummary;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/eva_ui_state.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../remote/agent_sign_in_page.dart';
import '../remote/agents_page.dart';
import 'eva_inbox_tab.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Screen 06 (`02 作戰核心 · Agent 切換`):
/// Dedicated independent Agent workspace switcher. Selecting DSH/DeepSeek, Antigravity,
/// Claude Code, Codex CLI, or OpenCode enters that Agent's dedicated session space (or starts
/// a fresh chat / sign-in flow directly in that Agent's interface).
class EvaAgentSwitchPage extends ConsumerWidget {
  const EvaAgentSwitchPage({super.key, this.onOpenDrawer});

  final VoidCallback? onOpenDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final connected = ref.watch(activeConnectionProvider).value != null;
    final activeBackend = ref.watch(activeAgentBackendProvider);
    final knownAgents = ref.watch(knownAgentsProvider);
    final dshSessions = ref.watch(sessionsProvider).value?.where((s) => s.parentSessionId == null).toList() ??
        const <SessionSummary>[];
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[];
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    int countForAgent(String backendId) {
      final liveIds = liveAgents.where((a) => a.backendId == backendId).map((a) => a.sessionId).toSet();
      final cachedExtra = cachedAgents
          .where((c) => c.backendId == backendId && !liveIds.contains(c.session.id))
          .length;
      return liveIds.length + cachedExtra;
    }

    void enterDshSpace() {
      Feel.tick();
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      unawaited(
        Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (ctx) => _DedicatedAgentSpacePage(
              title: 'DSH 專屬空間',
              agentFilterId: 'dsh',
              onOpenDrawer: onOpenDrawer,
            ),
          ),
        ),
      );
    }

    void newDshChat() {
      Feel.tick();
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      ref.read(currentSessionProvider.notifier).select(null);
      unawaited(
        Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (ctx) => ChatScreen(
              back: (label: '作战核心', onTap: () => Navigator.of(ctx).maybePop()),
            ),
          ),
        ),
      );
    }

    void enterExternalSpace(KnownAgent agent) {
      Feel.tick();
      if (agent.signInMissing) {
        unawaited(Navigator.of(context).push(AgentSignInPage.route(agent.id, choose: true)));
        return;
      }
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(agent.id));
      unawaited(
        Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (ctx) => _DedicatedAgentSpacePage(
              title: '${agent.label} 空間',
              agentFilterId: agent.id,
              onOpenDrawer: onOpenDrawer,
            ),
          ),
        ),
      );
    }

    void newExternalChat(KnownAgent agent) {
      Feel.tick();
      if (agent.signInMissing) {
        unawaited(Navigator.of(context).push(AgentSignInPage.route(agent.id, choose: true)));
        return;
      }
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(agent.id));
      unawaited(ref.read(agentChatProvider.notifier).newChat());
      unawaited(
        Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (ctx) => AgentChatScreen(
              back: (label: agent.label, onTap: () => Navigator.of(ctx).maybePop()),
            ),
          ),
        ),
      );
    }

    final cardFill = isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5);
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFF1A1C22).withValues(alpha: 0.10);

    return Scaffold(
      backgroundColor: tokens.canvasBg,
      body: Column(
        children: [
          // EVA Traditional Top Page Header ONLY
          Container(
            padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 0),
            color: tokens.canvasBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Material(
                      color: cardFill,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: cardBorder, width: 0.9),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => Navigator.of(context).maybePop(),
                        child: SizedBox(
                          width: 38,
                          height: 38,
                          child: Icon(Icons.arrow_back_ios_new_rounded, size: 16, color: tokens.textPrimary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '02',
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 34,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        color: tokens.accentPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '作戰核心',
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              color: tokens.textPrimary,
                              height: 1.05,
                            ),
                          ),
                          const Text(
                            'AGENT SWITCH · 选择进入独立作战空间',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.2, color: Color(0xFF7B808C)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '管理外部 Agent 后端',
                      onPressed: () {
                        Feel.tick();
                        unawaited(
                          Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => const AgentsPage())),
                        );
                      },
                      icon: Icon(Icons.tune_rounded, size: 20, color: tokens.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(height: 1.3, color: tokens.accentPrimary),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 24),
              children: [
                if (!connected)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: tokens.semanticWarning.withValues(alpha: isDark ? 0.14 : 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: tokens.semanticWarning.withValues(alpha: 0.40), width: 0.9),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.power_settings_new_rounded, size: 18, color: tokens.semanticWarning),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '本机核心未启动，启动后自动发现全部已安装 Agent 空间',
                            style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
                          ),
                        ),
                        TextButton(
                          onPressed: () => unawaited(
                            EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false)),
                          ),
                          child: const Text('启动'),
                        ),
                      ],
                    ),
                  ),

                // 1) Primary Built-in DSH / DeepSeek Space
                _AgentSpaceCard(
                  tokens: tokens,
                  cardFill: cardFill,
                  cardBorder: cardBorder,
                  kind: 'deepseek',
                  title: 'DSH · DeepSeek 主界面',
                  subtitle: '内置全功能 Agent · 透明记忆、手机技能与全部渠道',
                  statusText: connected ? '在线' : '待启动',
                  statusColor: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                  sessionCount: dshSessions.length,
                  selected: activeBackend == null,
                  onEnterSpace: enterDshSpace,
                  onNewChat: newDshChat,
                ),
                const SizedBox(height: 12),

                // 2) Live Discovered External Agents (Antigravity, Claude Code, Codex, OpenCode...)
                for (final agent in knownAgents) ...[
                  _AgentSpaceCard(
                    tokens: tokens,
                    cardFill: cardFill,
                    cardBorder: cardBorder,
                    kind: agent.id,
                    title: '${agent.label} 专属界面',
                    subtitle: agent.signInMissing
                        ? '需要登录账号后方可进入 ${agent.label} 独立空间'
                        : (agent.id == 'acp:agy'
                              ? 'Clash 强门禁护航 · 单聊上限 2 路 · 独立 Antigravity 会话'
                              : '直连本机 ${agent.label} 独立会话与工具链'),
                    statusText: agent.signInMissing ? '需登录' : '就绪',
                    statusColor: agent.signInMissing ? tokens.semanticWarning : tokens.semanticSuccess,
                    sessionCount: countForAgent(agent.id),
                    selected: activeBackend == agent.id,
                    onEnterSpace: () => enterExternalSpace(agent),
                    onNewChat: () => newExternalChat(agent),
                  ),
                  const SizedBox(height: 12),
                ],

                if (knownAgents.isEmpty && connected)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cardFill,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cardBorder, width: 0.9),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '尚未检测到其他外部 Agent',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '可在「管理外部 Agent 后端」中查看 Antigravity、Claude Code、Codex 或 OpenCode 的接入状态。',
                          style: TextStyle(fontSize: 12.2, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AgentSpaceCard extends StatelessWidget {
  const _AgentSpaceCard({
    required this.tokens,
    required this.cardFill,
    required this.cardBorder,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.statusText,
    required this.statusColor,
    required this.sessionCount,
    required this.selected,
    required this.onEnterSpace,
    required this.onNewChat,
  });

  final EvaThemeTokens tokens;
  final Color cardFill;
  final Color cardBorder;
  final String kind;
  final String title;
  final String subtitle;
  final String statusText;
  final Color statusColor;
  final int sessionCount;
  final bool selected;
  final VoidCallback onEnterSpace;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: selected ? tokens.accentPrimary.withValues(alpha: 0.72) : cardBorder,
          width: selected ? 1.25 : 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onEnterSpace,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: tokens.isDark ? const Color(0xFF1A202D) : const Color(0xFFF3F0E7),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: cardBorder, width: 0.7),
                      ),
                      child: Center(
                        child: EvaModelBrandIcon(kind: kind, size: 26, showBg: false, isDark: tokens.isDark),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15.2,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.22 : 0.12),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    '当前',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.accentPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, height: 1.35, color: tokens.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: tokens.isDark ? 0.16 : 0.10),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$statusText · $sessionCount 条会话',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: statusColor),
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: onNewChat,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('新建对话'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: onEnterSpace,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('进入空间'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dedicated per-Agent single-chat workspace reached from `02 作戰核心`.
class _DedicatedAgentSpacePage extends StatelessWidget {
  const _DedicatedAgentSpacePage({
    required this.title,
    required this.agentFilterId,
    this.onOpenDrawer,
  });

  final String title;
  final String agentFilterId;
  final VoidCallback? onOpenDrawer;

  @override
  Widget build(BuildContext context) {
    final tokens = EvaThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvasBg,
      body: EvaInboxTab(
        onOpenDrawer: onOpenDrawer ?? () => Navigator.of(context).maybePop(),
        showHomeBack: true,
        onBackToHome: () => Navigator.of(context).maybePop(),
        agentFilterId: agentFilterId,
        customHeaderTitle: title,
      ),
    );
  }
}
