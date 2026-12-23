import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/session_deletion_state.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../chat/media/media_format.dart' show chatTitleShown;
import '../hive/new_room_sheet.dart';
import '../hive/room_page.dart';
import '../remote/agent_sign_in_page.dart';
import '../shell/drawer/session_deletion.dart';
import 'eva_inbox_banner.dart' show EvaActionPill;
import 'eva_inbox_widgets.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

enum _InboxFilter { all, direct, hive, running, pending }

/// Tab 1: Unit-03 QQ9 / iOS 26 Liquid-Glass Message List Home backed 100% by
/// DSH Go 2.1.0's real sessions, external agents, and Hive rooms.
/// Tapping any conversation pushes the full-featured DSH / Agent / Hive screen
/// with native Cupertino edge-swipe back.
class EvaInboxTab extends ConsumerStatefulWidget {
  const EvaInboxTab({super.key, required this.onOpenDrawer});

  final VoidCallback onOpenDrawer;

  @override
  ConsumerState<EvaInboxTab> createState() => _EvaInboxTabState();
}

class _EvaInboxTabState extends ConsumerState<EvaInboxTab> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  _InboxFilter _filter = _InboxFilter.all;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      final next = _searchCtrl.text.trim().toLowerCase();
      if (next != _query) setState(() => _query = next);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openDshChat(String? sessionId) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
    ref.read(currentSessionProvider.notifier).select(sessionId);
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (ctx) => ChatScreen(
            back: (label: '消息', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openExternalAgent(String backendId, {bool newChat = false}) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(backendId));
    if (newChat) {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    }
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (ctx) => AgentChatScreen(
            back: (label: '消息', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openHiveRoom(String roomId) {
    Feel.tick();
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  Future<void> _showNewMenu(EvaThemeTokens tokens) async {
    Feel.tick();
    final agents = ref.read(knownAgentsProvider);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: EvaLiquidGlass(
            isDark: tokens.isDark,
            tint: tokens.glassFill,
            borderRadius: BorderRadius.circular(24),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('发起新会话', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
                const SizedBox(height: 10),
                EvaSheetActionRow(
                  icon: EvaModelBrandIcon(kind: 'deepseek', size: 32, isDark: tokens.isDark),
                  title: '新建主对话（DSH 多模型 / 手机技能）',
                  subtitle: '支持 DeepSeek、多渠道模型、记忆联想与手机操控',
                  tokens: tokens,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openDshChat(null);
                  },
                ),
                for (final a in agents.take(4))
                  EvaSheetActionRow(
                    icon: EvaModelBrandIcon(kind: a.id, size: 32, isDark: tokens.isDark),
                    title: '新建 ${a.label} 对话',
                    subtitle: a.signInMissing ? '需要先登录账号' : '直连本机 ${a.label} 引擎',
                    tokens: tokens,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      if (a.signInMissing) {
                        unawaited(Navigator.of(context).push(AgentSignInPage.route(a.id, choose: true)));
                      } else {
                        _openExternalAgent(a.id, newChat: true);
                      }
                    },
                  ),
                EvaSheetActionRow(
                  icon: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: tokens.accentSecondary.withValues(alpha: tokens.isDark ? 0.22 : 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.hexagon_outlined, size: 18, color: tokens.accentSecondary),
                  ),
                  title: '新建蜂巢协作群',
                  subtitle: '多模型并行评审方案、编码复核、独答对比',
                  tokens: tokens,
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final id = await showNewRoomSheet(context);
                    if (mounted && id != null) _openHiveRoom(id);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showRowMenu(String pinKey, {String? deleteSessionId}) async {
    Feel.tick();
    final pinned = ref.read(evaUiProvider).pinnedSessionIds.contains(pinKey);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
              title: Text(pinned ? '取消置顶' : '置顶到顶部'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(ref.read(evaUiProvider.notifier).togglePin(pinKey));
              },
            ),
            if (deleteSessionId != null)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                title: const Text('删除会话', style: TextStyle(color: Colors.redAccent)),
                onTap: () async {
                  final owner = SessionDeletionOwner.capture(ProviderScope.containerOf(context, listen: false));
                  Navigator.of(ctx).pop();
                  if (owner != null && mounted) {
                    await deleteSessionsFlow(context, ref, [deleteSessionId], owner: owner);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final conn = ref.watch(activeConnectionProvider).value;
    final runtimePhase = ref.watch(localRuntimeProvider.select((r) => r.status.phase));
    final connected = conn != null;
    final sessions = ref.watch(sessionsProvider).value ?? const <SessionSummary>[];
    final pendingMap = ref.watch(pendingInteractionsProvider);
    final unreadSet = ref.watch(unreadSessionIdsProvider);
    final hiveModel = ref.watch(hiveProvider);
    final knownAgents = ref.watch(knownAgentsProvider);
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];

    final pendingLive = liveAgents.where((s) => s.status == 'requires-action').toList();
    final pendingHive = hiveModel.rooms.where((r) => r.question != null).toList();
    final totalPending = pendingMap.length + pendingLive.length + pendingHive.length;
    final anyRunning = sessions.any((s) => s.running) || liveAgents.any((s) => s.status == 'running');

    final entries = <EvaInboxEntry>[];
    for (final s in sessions.where((s) => s.parentSessionId == null)) {
      final rawTitle = s.title?.trim();
      final title = rawTitle != null && rawTitle.isNotEmpty ? chatTitleShown(rawTitle) : '未命名对话';
      final pendingKind = pendingMap[s.sessionId];
      final key = 'dsh:${s.sessionId}';
      entries.add(EvaInboxEntry(
        key: key,
        title: title,
        subtitle: pendingKind != null
            ? '${pendingKind.label} · 点击立即处理'
            : s.running
            ? '正在思考与执行中…'
            : (s.cwd?.split('/').last ?? 'DSH 主对话'),
        kind: 'deepseek',
        isHive: false,
        running: s.running,
        pending: pendingKind != null,
        unread: unreadSet.contains(s.sessionId),
        pinned: eva.pinnedSessionIds.contains(key),
        updatedMs: s.updatedAt.millisecondsSinceEpoch,
        onTap: () => _openDshChat(s.sessionId),
        onLongPress: () => unawaited(_showRowMenu(key, deleteSessionId: s.sessionId)),
      ));
    }
    for (final r in hiveModel.rooms) {
      final key = 'room:${r.id}';
      final title = r.view.title.isNotEmpty ? r.view.title : '蜂巢协作群';
      final firstAgent = r.view.seats.values.firstOrNull?.agent ?? 'antigravity';
      final lastSay = r.view.records.reversed.where((x) => (x.say ?? '').trim().isNotEmpty).firstOrNull?.say?.trim();
      final busy = r.view.tasks.values.any((t) => t.state == RoomTaskState.doing);
      entries.add(EvaInboxEntry(
        key: key,
        title: title,
        subtitle: r.question != null ? '待你拍板 · ${r.question!.title}' : (lastSay ?? '${r.view.seats.length} 个模型协作群'),
        kind: firstAgent,
        isHive: true,
        running: busy,
        pending: r.question != null,
        unread: r.question != null,
        pinned: eva.pinnedSessionIds.contains(key),
        updatedMs: r.last,
        onTap: () => _openHiveRoom(r.id),
        onLongPress: () => unawaited(_showRowMenu(key)),
      ));
    }
    for (final a in liveAgents) {
      final key = 'agent:${a.key}';
      final title = a.title?.trim().isNotEmpty == true ? a.title!.trim() : a.backendId;
      entries.add(EvaInboxEntry(
        key: key,
        title: title,
        subtitle: a.status == 'requires-action'
            ? '等待你审批/回复'
            : a.status == 'running'
            ? '${a.model ?? a.backendId} · 运行中'
            : (a.model ?? a.backendId),
        kind: a.backendId,
        isHive: false,
        running: a.status == 'running',
        pending: a.status == 'requires-action',
        unread: a.status == 'requires-action',
        pinned: eva.pinnedSessionIds.contains(key),
        updatedMs: (a.lastActive ?? DateTime.now()).millisecondsSinceEpoch,
        onTap: () => _openExternalAgent(a.backendId),
        onLongPress: () => unawaited(_showRowMenu(key)),
      ));
    }

    final filtered = entries.where((e) {
      if (_query.isNotEmpty && !e.title.toLowerCase().contains(_query) && !e.subtitle.toLowerCase().contains(_query)) {
        return false;
      }
      return switch (_filter) {
        _InboxFilter.all => true,
        _InboxFilter.direct => !e.isHive,
        _InboxFilter.hive => e.isHive,
        _InboxFilter.running => e.running,
        _InboxFilter.pending => e.pending,
      };
    }).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        if (a.pending != b.pending) return a.pending ? -1 : 1;
        return b.updatedMs.compareTo(a.updatedMs);
      });

    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final listBg = eva.isStandard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF6F8FC)) : tokens.canvasBg;

    return Container(
      color: listBg,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(16, topPad + 10, 10, 10),
            decoration: BoxDecoration(
              color: listBg,
              border: Border(bottom: BorderSide(color: tokens.hairline, width: 0.65)),
            ),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () {
                    Feel.tick();
                    widget.onOpenDrawer();
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: anyRunning ? tokens.accentSecondary : tokens.accentPrimary.withValues(alpha: 0.65),
                            width: anyRunning ? 2.0 : 1.4,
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
                            border: Border.all(color: listBg, width: 2),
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
                    onTap: widget.onOpenDrawer,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '消息',
                              style: TextStyle(
                                fontSize: 20.5,
                                fontWeight: FontWeight.w700,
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
                              ? (eva.isEva ? '${tokens.displayTitle} 在线 · 点头像打开指挥抽屉' : '本机引擎就绪 · 点头像打开设置')
                              : '等待本机核心引擎连接…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.6,
                            color: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                EvaCleanIconBtn(
                  icon: Icons.add_rounded,
                  color: tokens.textPrimary,
                  size: 26,
                  tooltip: '新建对话 / 蜂巢群',
                  onTap: () => unawaited(_showNewMenu(tokens)),
                ),
              ],
            ),
          ),

          Expanded(
            child: RefreshIndicator(
              color: tokens.accentPrimary,
              onRefresh: () async {
                ref.invalidate(sessionsProvider);
                ref.invalidate(agentLiveProvider);
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: EdgeInsets.fromLTRB(14, 10, 14, (bottomPad > 0 ? bottomPad : 12) + 92),
                children: [
                  if (!connected && runtimePhase == RuntimePhase.installed) ...[
                    EvaLiquidGlass(
                      isDark: isDark,
                      tint: tokens.semanticWarning.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(18),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Icon(Icons.power_settings_new_rounded, size: 19, color: tokens.semanticWarning),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '本机核心引擎未启动',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                            ),
                          ),
                          FilledButton(
                            onPressed: () => unawaited(
                              EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false)),
                            ),
                            child: const Text('一键启动'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  if (totalPending > 0) ...[
                    EvaLiquidGlass(
                      isDark: isDark,
                      tint: tokens.semanticWarning.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(18),
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.gavel_rounded, size: 15, color: tokens.semanticWarning),
                              const SizedBox(width: 6),
                              Text(
                                '全局待你拍板 $totalPending 项',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: 6,
                              children: [
                                for (final e in entries.where((x) => x.pending).take(4))
                                  EvaActionPill(
                                    icon: e.isHive ? Icons.hexagon_outlined : Icons.verified_user_outlined,
                                    label: e.title.length <= 12 ? e.title : '${e.title.substring(0, 12)}…',
                                    accent: tokens.semanticWarning,
                                    onTap: e.onTap,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE9EEF5),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 18, color: tokens.textMuted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _searchCtrl,
                            style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: '搜索对话、蜂巢群或模型…',
                              hintStyle: TextStyle(fontSize: 13.5, color: tokens.textMuted),
                            ),
                          ),
                        ),
                        if (_query.isNotEmpty)
                          GestureDetector(
                            onTap: () => _searchCtrl.clear(),
                            child: Icon(Icons.close_rounded, size: 16, color: tokens.textMuted),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 8,
                      children: [
                        EvaQuickAgentChip(
                          kind: 'deepseek',
                          label: '主对话',
                          tokens: tokens,
                          onTap: () => _openDshChat(null),
                        ),
                        for (final agent in knownAgents)
                          EvaQuickAgentChip(
                            kind: agent.id,
                            label: agent.label,
                            busy: liveAgents.any((l) => l.backendId == agent.id && l.status == 'running'),
                            tokens: tokens,
                            onTap: () => agent.signInMissing
                                ? unawaited(Navigator.of(context).push(AgentSignInPage.route(agent.id, choose: true)))
                                : _openExternalAgent(agent.id),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 6,
                      children: [
                        for (final (f, label) in [
                          (_InboxFilter.all, '全部'),
                          (_InboxFilter.direct, '单聊'),
                          (_InboxFilter.hive, '蜂巢协作'),
                          (_InboxFilter.running, '运行中'),
                          (_InboxFilter.pending, totalPending > 0 ? '待拍板 $totalPending' : '待拍板'),
                        ])
                          EvaInboxFilterPill(
                            label: label,
                            selected: _filter == f,
                            tokens: tokens,
                            onTap: () {
                              Feel.tick();
                              setState(() => _filter = f);
                            },
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  if (filtered.isEmpty)
                    EvaLiquidGlass(
                      isDark: isDark,
                      tint: tokens.glassFill,
                      borderRadius: BorderRadius.circular(22),
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
                      child: Column(
                        children: [
                          if (eva.effectiveShowPortrait)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: EvaWelcomeHero(state: eva),
                            ),
                          Text(
                            _query.isNotEmpty ? '没有匹配的对话' : tokens.emptyGreeting,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tokens.emptySubtitle,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.2, color: tokens.textSecondary),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () => _openDshChat(null),
                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 17),
                            label: const Text('开始第一条对话'),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final entry in filtered)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: EvaInboxRowCard(entry: entry, tokens: tokens),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
