import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/composer_insert.dart';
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

enum _DeckFilter { all, direct, external, hive, running, pending }

/// Tab 1: Rebuild-EVA Tactical Command Deck Home.
/// Goes beyond a static chat list: top telemetry pulse + direct Quick Launch Composer
/// + unified DSH / cached & live external Agent / Hive conversation stream + batch manage mode.
class EvaInboxTab extends ConsumerStatefulWidget {
  const EvaInboxTab({super.key, required this.onOpenDrawer});

  final VoidCallback onOpenDrawer;

  @override
  ConsumerState<EvaInboxTab> createState() => _EvaInboxTabState();
}

class _EvaInboxTabState extends ConsumerState<EvaInboxTab> {
  final _searchCtrl = TextEditingController();
  final _quickCmdCtrl = TextEditingController();
  String _query = '';
  _DeckFilter _filter = _DeckFilter.all;
  String? _quickTargetBackend; // null = DSH main chat
  bool _manageMode = false;
  final Set<String> _selectedKeys = {};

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
    _quickCmdCtrl.dispose();
    super.dispose();
  }

  void _openDshChat(String? sessionId, {String? prefillPrompt}) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
    ref.read(currentSessionProvider.notifier).select(sessionId);
    if (prefillPrompt != null && prefillPrompt.trim().isNotEmpty) {
      ref.read(composerInsertProvider.notifier).request(
            ComposerInsert(token: prefillPrompt.trim(), sessionId: sessionId),
          );
    }
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (ctx) => ChatScreen(
            back: (label: '指挥台', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openExternalAgent(
    String backendId, {
    bool newChat = false,
    AgentSessionSummary? resumeSummary,
    String? prefillPrompt,
  }) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(backendId));
    if (prefillPrompt != null && prefillPrompt.trim().isNotEmpty) {
      ref.read(agentDraftProvider.notifier).put(prefillPrompt.trim());
    }
    if (resumeSummary != null) {
      unawaited(ref.read(agentChatProvider.notifier).resume(resumeSummary));
    } else if (newChat) {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    }
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (ctx) => AgentChatScreen(
            back: (label: '指挥台', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openHiveRoom(String roomId) {
    Feel.tick();
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  void _launchQuickCommand(List<KnownAgent> agents) {
    final text = _quickCmdCtrl.text.trim();
    _quickCmdCtrl.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    final target = _quickTargetBackend;
    if (target == null) {
      _openDshChat(null, prefillPrompt: text);
      return;
    }
    final found = agents.where((a) => a.id == target).firstOrNull;
    if (found != null && found.signInMissing) {
      unawaited(Navigator.of(context).push(AgentSignInPage.route(found.id, choose: true)));
      return;
    }
    _openExternalAgent(target, newChat: true, prefillPrompt: text);
  }

  void _cycleQuickTarget(List<KnownAgent> agents) {
    Feel.tick();
    final targets = <String?>[null, ...agents.map((a) => a.id)];
    final idx = targets.indexOf(_quickTargetBackend);
    setState(() => _quickTargetBackend = targets[(idx + 1) % targets.length]);
  }

  Future<void> _batchDelete(List<EvaInboxEntry> entries) async {
    final dshIds = [
      for (final e in entries)
        if (_selectedKeys.contains(e.key) && e.dshSessionId != null) e.dshSessionId!,
    ];
    if (dshIds.isEmpty) {
      setState(() {
        _manageMode = false;
        _selectedKeys.clear();
      });
      return;
    }
    final owner = SessionDeletionOwner.capture(ProviderScope.containerOf(context, listen: false));
    if (owner != null && mounted) {
      await deleteSessionsFlow(context, ref, dshIds, owner: owner);
    }
    if (mounted) {
      setState(() {
        _manageMode = false;
        _selectedKeys.clear();
      });
    }
  }

  Future<void> _batchPin() async {
    final ctrl = ref.read(evaUiProvider.notifier);
    for (final k in _selectedKeys) {
      await ctrl.togglePin(k);
    }
    if (mounted) {
      setState(() {
        _manageMode = false;
        _selectedKeys.clear();
      });
    }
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
                Text('发起新任务', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
                const SizedBox(height: 10),
                EvaSheetActionRow(
                  icon: EvaModelBrandIcon(kind: 'deepseek', size: 32, isDark: tokens.isDark),
                  title: '新建主对话（DSH 多模型 / 手机技能）',
                  subtitle: '支持 DeepSeek、多渠道模型、透明记忆与手机操控',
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
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];

    final entries = <EvaInboxEntry>[];
    final liveAgentSessionKeys = <String>{};

    // 1) DSH Sessions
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
        dshSessionId: s.sessionId,
        onTap: () => _openDshChat(s.sessionId),
        onLongPress: () => unawaited(_showRowMenu(key, deleteSessionId: s.sessionId)),
      ));
    }

    // 2) Live External Agent Sessions
    for (final a in liveAgents) {
      liveAgentSessionKeys.add('${a.backendId}:${a.sessionId}');
      final key = 'agent:${a.backendId}:${a.sessionId}';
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
        badgeTag: a.backendId == 'acp:agy' ? 'AGY' : '外接',
        onTap: () => _openExternalAgent(a.backendId),
        onLongPress: () => unawaited(_showRowMenu(key)),
      ));
    }

    // 3) Passively Cached Dormant External Agent History (Antigravity / Claude / Codex / OpenCode)
    for (final c in cachedAgents) {
      if (liveAgentSessionKeys.contains('${c.backendId}:${c.session.id}')) continue;
      final key = 'agent:${c.backendId}:${c.session.id}';
      final title = c.session.title.trim().isNotEmpty ? c.session.title.trim() : '${c.backendLabel} 历史对话';
      entries.add(EvaInboxEntry(
        key: key,
        title: title,
        subtitle: '${c.backendLabel}${c.session.model != null ? ' · ${c.session.model}' : ''} · 点击唤醒续聊',
        kind: c.backendId,
        isHive: false,
        running: false,
        pending: false,
        unread: false,
        pinned: eva.pinnedSessionIds.contains(key),
        updatedMs: c.session.updatedAt?.millisecondsSinceEpoch ?? 0,
        badgeTag: c.backendId == 'acp:agy' ? 'AGY' : c.backendLabel,
        onTap: () => _openExternalAgent(c.backendId, resumeSummary: c.session),
        onLongPress: () => unawaited(_showRowMenu(key)),
      ));
    }

    // 4) Hive Collaboration Rooms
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
        badgeTag: '蜂巢',
        onTap: () => _openHiveRoom(r.id),
        onLongPress: () => unawaited(_showRowMenu(key)),
      ));
    }

    final totalRunning = entries.where((e) => e.running).length;
    final totalPending = entries.where((e) => e.pending).length;
    final filtered = entries.where((e) {
      if (_query.isNotEmpty && !e.title.toLowerCase().contains(_query) && !e.subtitle.toLowerCase().contains(_query)) {
        return false;
      }
      return switch (_filter) {
        _DeckFilter.all => true,
        _DeckFilter.direct => !e.isHive && e.dshSessionId != null,
        _DeckFilter.external => !e.isHive && e.dshSessionId == null,
        _DeckFilter.hive => e.isHive,
        _DeckFilter.running => e.running,
        _DeckFilter.pending => e.pending,
      };
    }).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        if (a.pending != b.pending) return a.pending ? -1 : 1;
        return b.updatedMs.compareTo(a.updatedMs);
      });

    final activeQuickAgent = _quickTargetBackend == null
        ? null
        : knownAgents.where((a) => a.id == _quickTargetBackend).firstOrNull;
    final quickKind = activeQuickAgent?.id ?? 'deepseek';
    final quickLabel = activeQuickAgent?.label ?? '主对话';
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final bgTop = eva.isStandard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF6F8FC)) : tokens.sceneTop;
    final bgBottom = eva.isStandard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF2F5FA)) : tokens.sceneBottom;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bgTop, bgBottom]),
      ),
      child: Stack(
        children: [
          Column(
            children: [
              EvaCommandDeckHeader(
                eva: eva,
                tokens: tokens,
                bgTop: bgTop,
                connected: connected,
                totalRunning: totalRunning,
                hasEntries: entries.isNotEmpty,
                manageMode: _manageMode,
                selectedCount: _selectedKeys.length,
                allSelected: _selectedKeys.length == filtered.length && filtered.isNotEmpty,
                onOpenDrawer: () {
                  Feel.tick();
                  widget.onOpenDrawer();
                },
                onEnterManage: () {
                  Feel.tick();
                  setState(() {
                    _manageMode = true;
                    _selectedKeys.clear();
                  });
                },
                onCancelManage: () => setState(() {
                  _manageMode = false;
                  _selectedKeys.clear();
                }),
                onToggleSelectAll: () {
                  setState(() {
                    if (_selectedKeys.length == filtered.length && filtered.isNotEmpty) {
                      _selectedKeys.clear();
                    } else {
                      _selectedKeys
                        ..clear()
                        ..addAll(filtered.map((e) => e.key));
                    }
                  });
                },
                onNewTap: () => unawaited(_showNewMenu(tokens)),
              ),

              Expanded(
                child: RefreshIndicator(
                  color: tokens.accentPrimary,
                  onRefresh: () async {
                    ref.invalidate(sessionsProvider);
                    ref.invalidate(agentLiveProvider);
                    ref.invalidate(evaCachedAgentSessionsProvider);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    padding: EdgeInsets.fromLTRB(14, 10, 14, (bottomPad > 0 ? bottomPad : 12) + 96),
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

                      // 1) Tactical Telemetry Strip
                      EvaTelemetryStrip(
                        tokens: tokens,
                        connected: connected,
                        runningCount: totalRunning,
                        pendingCount: totalPending,
                        hiveCount: hiveModel.rooms.length,
                        onTapRunning: () => setState(() => _filter = _DeckFilter.running),
                        onTapPending: () => setState(() => _filter = _DeckFilter.pending),
                        onTapHive: () => ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive),
                      ),
                      const SizedBox(height: 10),

                      // 2) Direct Quick Launch Command Composer (launch straight from home!)
                      EvaQuickCommandBar(
                        controller: _quickCmdCtrl,
                        tokens: tokens,
                        targetKind: quickKind,
                        targetLabel: quickLabel,
                        hint: eva.isEva ? '直接下达指令给${EvaThemeTokens.characterShortLabel(eva.character)}…' : '输入指令立即开始对话…',
                        onCycleTarget: () => _cycleQuickTarget(knownAgents),
                        onLaunch: () => _launchQuickCommand(knownAgents),
                      ),
                      const SizedBox(height: 10),

                      // 3) Global Pending Approvals Strip
                      if (totalPending > 0) ...[
                        EvaLiquidGlass(
                          isDark: isDark,
                          tint: tokens.semanticDanger.withValues(alpha: isDark ? 0.16 : 0.09),
                          borderRadius: BorderRadius.circular(18),
                          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.gavel_rounded, size: 15, color: tokens.semanticDanger),
                                  const SizedBox(width: 6),
                                  Text(
                                    '待你拍板 $totalPending 项',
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
                                        accent: tokens.semanticDanger,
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

                      // 4) Search & Filter Row
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              height: 36,
                              padding: const EdgeInsets.symmetric(horizontal: 11),
                              decoration: BoxDecoration(
                                color: isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE9EEF5),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.search_rounded, size: 16, color: tokens.textMuted),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: TextField(
                                      controller: _searchCtrl,
                                      style: TextStyle(fontSize: 13, color: tokens.textPrimary),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        border: InputBorder.none,
                                        hintText: '筛选历史会话、外接模型或蜂巢群…',
                                        hintStyle: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                                      ),
                                    ),
                                  ),
                                  if (_query.isNotEmpty)
                                    GestureDetector(
                                      onTap: () => _searchCtrl.clear(),
                                      child: Icon(Icons.close_rounded, size: 15, color: tokens.textMuted),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),

                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 6,
                          children: [
                            for (final (f, label) in [
                              (_DeckFilter.all, '全部'),
                              (_DeckFilter.direct, '主对话'),
                              (_DeckFilter.external, '外接模型'),
                              (_DeckFilter.hive, '蜂巢协作'),
                              (_DeckFilter.running, '运行中'),
                              (_DeckFilter.pending, totalPending > 0 ? '待拍板 $totalPending' : '待拍板'),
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
                      const SizedBox(height: 11),

                      if (filtered.isEmpty)
                        EvaLiquidGlass(
                          isDark: isDark,
                          tint: tokens.glassFill,
                          borderRadius: BorderRadius.circular(22),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                          child: Column(
                            children: [
                              if (eva.effectiveShowPortrait)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: EvaWelcomeHero(state: eva),
                                ),
                              Text(
                                _query.isNotEmpty ? '没有匹配的会话记录' : tokens.emptyGreeting,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                tokens.emptySubtitle,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                              ),
                            ],
                          ),
                        )
                      else
                        for (final entry in filtered)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: EvaInboxRowCard(
                              entry: entry,
                              tokens: tokens,
                              manageMode: _manageMode,
                              selected: _selectedKeys.contains(entry.key),
                              onToggleSelect: () {
                                Feel.tick();
                                setState(() {
                                  if (!_selectedKeys.add(entry.key)) _selectedKeys.remove(entry.key);
                                });
                              },
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Batch Action Bar floating above the bottom island when in manage mode
          if (_manageMode && _selectedKeys.isNotEmpty)
            Positioned(
              left: 20,
              right: 20,
              bottom: (bottomPad > 0 ? bottomPad : 10) + 74,
              child: EvaLiquidGlass(
                isDark: isDark,
                tint: tokens.glassFill,
                borderRadius: BorderRadius.circular(24),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => unawaited(_batchPin()),
                        icon: const Icon(Icons.push_pin_outlined, size: 17),
                        label: Text('置顶/取消 (${_selectedKeys.length})'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: tokens.semanticDanger),
                        onPressed: () => unawaited(_batchDelete(entries)),
                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                        label: const Text('删除选中'),
                      ),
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
