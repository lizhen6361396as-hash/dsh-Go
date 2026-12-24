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
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/eva_ui_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/session_deletion_state.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../chat/media/media_format.dart' show chatTitleShown;
import '../shell/drawer/session_deletion.dart';
import 'eva_combat_cores_sheet.dart';
import 'eva_inbox_widgets.dart';
import 'eva_theme.dart';

/// Unified All-Combat-Core 1v1 Single-Chat List (`01 终端对话`) matching Phone 3 of
/// `eva-true-nerv-design-system.jpg`.
/// - Strictly isolates 1v1 chats from `NERV 指挥部` (ZERO Hive rooms ever appear here).
/// - Merges DSH/DeepSeek + live external Combat Cores + passively cached dormant agent history
///   chronologically with small 26dp official Combat Core icons.
/// - ZERO hardcoded top row of unconfigured agents.
class EvaInboxTab extends ConsumerStatefulWidget {
  const EvaInboxTab({
    super.key,
    required this.onOpenDrawer,
    this.showHomeBack = false,
    this.onBackToHome,
    this.initialSearchOpen = false,
    this.agentFilterId,
    this.customHeaderTitle,
  });

  final VoidCallback onOpenDrawer;
  final bool showHomeBack;
  final VoidCallback? onBackToHome;
  final bool initialSearchOpen;

  /// Optional dedicated-Agent filter (`null` = all unified single chats, `'dsh'` = DSH/DeepSeek only,
  /// or an external backend id such as `'acp:agy'`).
  final String? agentFilterId;

  /// Optional EVA Traditional header override when viewing a dedicated Agent space.
  final String? customHeaderTitle;

  @override
  ConsumerState<EvaInboxTab> createState() => _EvaInboxTabState();
}

class _EvaInboxTabState extends ConsumerState<EvaInboxTab> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searchOpen = false;
  String _query = '';
  bool _manageMode = false;
  final Set<String> _selectedKeys = {};

  @override
  void initState() {
    super.initState();
    _searchOpen = widget.initialSearchOpen;
    _searchCtrl.addListener(() {
      final next = _searchCtrl.text.trim().toLowerCase();
      if (next != _query) setState(() => _query = next);
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant EvaInboxTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initialSearchOpen && widget.initialSearchOpen && !_searchOpen) {
      setState(() => _searchOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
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
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openExternalAgent(String backendId, {bool newChat = false, AgentSessionSummary? resumeSummary}) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(backendId));
    if (resumeSummary != null) {
      unawaited(ref.read(agentChatProvider.notifier).resume(resumeSummary));
    } else if (newChat) {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    }
    unawaited(
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (ctx) => AgentChatScreen(
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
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
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];

    // Unified 1v1 Single-Chat entries ONLY (STRICTLY ZERO Hive rooms!)
    final filterId = widget.agentFilterId;
    final entries = <EvaInboxEntry>[];
    final liveAgentSessionKeys = <String>{};

    // 1) Built-in DSH / DeepSeek 1v1 sessions
    if (filterId == null || filterId == 'dsh') {
      for (final s in sessions.where((s) => s.parentSessionId == null)) {
        final rawTitle = s.title?.trim();
        final title = rawTitle != null && rawTitle.isNotEmpty ? chatTitleShown(rawTitle) : '未命名对话';
        final pendingKind = pendingMap[s.sessionId];
        final key = 'dsh:${s.sessionId}';
        entries.add(
          EvaInboxEntry(
            key: key,
            title: title,
            subtitle: pendingKind != null
                ? '${pendingKind.label} · 点击立即处理'
                : s.running
                ? 'DeepSeek · 正在执行中…'
                : (s.cwd?.split('/').last ?? 'DeepSeek / DSH 主核心'),
            kind: 'deepseek',
            running: s.running,
            pending: pendingKind != null,
            unread: unreadSet.contains(s.sessionId),
            pinned: eva.pinnedSessionIds.contains(key),
            updatedMs: s.updatedAt.millisecondsSinceEpoch,
            dshSessionId: s.sessionId,
            coreLabel: 'DeepSeek',
            onTap: () => _openDshChat(s.sessionId),
            onLongPress: () => unawaited(_showRowMenu(key, deleteSessionId: s.sessionId)),
          ),
        );
      }
    }

    // 2) Live External Combat Core 1v1 sessions
    if (filterId == null || filterId != 'dsh') {
      for (final a in liveAgents) {
        if (filterId != null && a.backendId != filterId) continue;
        liveAgentSessionKeys.add('${a.backendId}:${a.sessionId}');
        final key = 'agent:${a.backendId}:${a.sessionId}';
        final title = a.title?.trim().isNotEmpty == true ? a.title!.trim() : a.backendId;
        entries.add(
          EvaInboxEntry(
            key: key,
            title: title,
            subtitle: a.status == 'requires-action'
                ? '等待你审批/回复'
                : a.status == 'running'
                ? '${a.model ?? a.backendId} · 正在执行中…'
                : (a.model ?? a.backendId),
            kind: a.backendId,
            running: a.status == 'running',
            pending: a.status == 'requires-action',
            unread: a.status == 'requires-action',
            pinned: eva.pinnedSessionIds.contains(key),
            updatedMs: (a.lastActive ?? DateTime.now()).millisecondsSinceEpoch,
            coreLabel: a.backendId == 'acp:agy' ? 'Antigravity' : a.backendId,
            onTap: () => _openExternalAgent(a.backendId),
            onLongPress: () => unawaited(_showRowMenu(key)),
          ),
        );
      }

      // 3) Passively Cached Dormant External Combat Core History (Antigravity / Claude / Codex / OpenCode)
      // Never wakes `agy acp` silently.
      for (final c in cachedAgents) {
        if (filterId != null && c.backendId != filterId) continue;
        if (liveAgentSessionKeys.contains('${c.backendId}:${c.session.id}')) continue;
        final key = 'agent:${c.backendId}:${c.session.id}';
        final title = c.session.title.trim().isNotEmpty ? c.session.title.trim() : '${c.backendLabel} 历史对话';
        entries.add(
          EvaInboxEntry(
            key: key,
            title: title,
            subtitle: '${c.backendLabel}${c.session.model != null ? ' · ${c.session.model}' : ''}',
            kind: c.backendId,
            running: false,
            pending: false,
            unread: false,
            pinned: eva.pinnedSessionIds.contains(key),
            updatedMs: c.session.updatedAt?.millisecondsSinceEpoch ?? 0,
            coreLabel: c.backendLabel,
            onTap: () => _openExternalAgent(c.backendId, resumeSummary: c.session),
            onLongPress: () => unawaited(_showRowMenu(key)),
          ),
        );
      }
    }

    final totalPending = entries.where((e) => e.pending).length;
    final filtered = entries.where((e) {
      if (_query.isEmpty) return true;
      return e.title.toLowerCase().contains(_query) ||
          e.subtitle.toLowerCase().contains(_query) ||
          (e.coreLabel?.toLowerCase().contains(_query) ?? false);
    }).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        if (a.pending != b.pending) return a.pending ? -1 : 1;
        return b.updatedMs.compareTo(a.updatedMs);
      });

    return ColoredBox(
      color: tokens.canvasBg,
      child: Stack(
        children: [
          Column(
            children: [
              EvaSingleChatHeader(
                tokens: tokens,
                compactMode: eva.isStandard,
                showHomeBack: widget.showHomeBack && (eva.isEva || filterId != null),
                headerTitle: widget.customHeaderTitle,
                headerNumber: filterId != null ? '02' : '01',
                searchOpen: _searchOpen,
                searchController: _searchCtrl,
                searchFocus: _searchFocus,
                manageMode: _manageMode,
                hasEntries: entries.isNotEmpty,
                selectedCount: _selectedKeys.length,
                allSelected: _selectedKeys.length == filtered.length && filtered.isNotEmpty,
                onBackToHome: () {
                  Feel.tick();
                  widget.onBackToHome?.call();
                },
                onOpenDrawer: () {
                  Feel.tick();
                  widget.onOpenDrawer();
                },
                onToggleSearch: () {
                  Feel.tick();
                  setState(() {
                    _searchOpen = !_searchOpen;
                    if (!_searchOpen) {
                      _searchCtrl.clear();
                      _searchFocus.unfocus();
                    } else {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _searchFocus.requestFocus();
                      });
                    }
                  });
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
                onNewTap: () {
                  if (filterId == 'dsh') {
                    _openDshChat(null);
                  } else if (filterId != null) {
                    _openExternalAgent(filterId, newChat: true);
                  } else {
                    unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens));
                  }
                },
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
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (!connected && runtimePhase == RuntimePhase.installed)
                        Container(
                          margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: tokens.semanticWarning.withValues(alpha: isDark ? 0.14 : 0.09),
                            border: Border.all(color: tokens.semanticWarning.withValues(alpha: 0.42), width: 0.8),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.power_settings_new_rounded, size: 17, color: tokens.semanticWarning),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '本机核心引擎未启动',
                                  style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                                ),
                              ),
                              TextButton(
                                onPressed: () => unawaited(
                                  EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false)),
                                ),
                                child: const Text('一键启动'),
                              ),
                            ],
                          ),
                        ),

                      if (totalPending > 0)
                        Builder(
                          builder: (_) {
                            final firstPending = entries.firstWhere((x) => x.pending);
                            return InkWell(
                              onTap: firstPending.onTap,
                              child: Container(
                                margin: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: tokens.semanticDanger.withValues(alpha: isDark ? 0.16 : 0.08),
                                  border: Border(
                                    left: BorderSide(color: tokens.semanticDanger, width: 3),
                                    top: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                    right: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                    bottom: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.priority_high_rounded, size: 15, color: tokens.semanticDanger),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '$totalPending 项单聊待你处理 · ${firstPending.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.4,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.semanticDanger,
                                        ),
                                      ),
                                    ),
                                    Icon(Icons.chevron_right_rounded, size: 16, color: tokens.semanticDanger),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),

                      if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(28, 64, 28, 32),
                          child: Column(
                            children: [
                              Text(
                                _query.isNotEmpty ? '没有匹配的单聊记录' : '暂无终端对话',
                                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: tokens.textPrimary),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _query.isNotEmpty
                                    ? '可换个关键词搜索，或点击右上角 + 发起新会话'
                                    : '点击下方 + 或右上角选择作战核心，所有单聊将按时间统一汇合于此',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.2, height: 1.5, color: tokens.textSecondary),
                              ),
                              if (_query.isEmpty) ...[
                                const SizedBox(height: 18),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: tokens.accentPrimary,
                                    side: BorderSide(color: tokens.accentPrimary, width: 1.1),
                                    shape: const RoundedRectangleBorder(),
                                  ),
                                  onPressed: () => unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens)),
                                  icon: const Icon(Icons.add_rounded, size: 17),
                                  label: const Text('选择作战核心并开始对话'),
                                ),
                              ],
                            ],
                          ),
                        )
                      else
                        for (int i = 0; i < filtered.length; i++) ...[
                          if (i > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 55, right: 16),
                              child: Divider(height: 1, thickness: 0.55, color: tokens.hairline),
                            ),
                          EvaInboxRowCard(
                            entry: filtered[i],
                            tokens: tokens,
                            compact: eva.isStandard,
                            manageMode: _manageMode,
                            selected: _selectedKeys.contains(filtered[i].key),
                            onToggleSelect: () {
                              Feel.tick();
                              setState(() {
                                if (!_selectedKeys.add(filtered[i].key)) _selectedKeys.remove(filtered[i].key);
                              });
                            },
                          ),
                        ],
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Batch Action Bar in manage mode
          if (_manageMode && _selectedKeys.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border.all(color: tokens.accentPrimary, width: 1.0),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(_batchPin()),
                        icon: const Icon(Icons.push_pin_outlined, size: 16),
                        label: Text('置顶 (${_selectedKeys.length})'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: tokens.semanticDanger),
                        onPressed: () => unawaited(_batchDelete(entries)),
                        icon: const Icon(Icons.delete_outline_rounded, size: 16),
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
