import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/agent_archive_state.dart';
import '../../state/connection_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

/// 已归档的 Antigravity 会话：可恢复，或在本机 DSH Go 中彻底隐藏。
class AntigravityArchivePage extends ConsumerStatefulWidget {
  const AntigravityArchivePage({super.key});

  @override
  ConsumerState<AntigravityArchivePage> createState() => _AntigravityArchivePageState();
}

class _AntigravityArchivePageState extends ConsumerState<AntigravityArchivePage> {
  bool _loading = true;
  String? _error;
  List<AgentSessionSummary> _sessions = const [];
  final Set<String> _busyIds = <String>{};

  void _toast(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connection = ref.read(activeConnectionProvider).value;
      final client = connection?.client;
      if (client == null) throw Exception('当前没有连接的主机');
      final sessions = await client.agentBackendSessions('acp:agy');
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '读取 Antigravity 历史会话失败：$e';
        });
      }
    }
  }

  Future<void> _restore(String id) async {
    if (!_busyIds.add(id)) return;
    setState(() {});
    try {
      await ref.read(agentArchiveProvider.notifier).restore(id);
      if (mounted) _toast('已恢复到 Antigravity 历史列表');
    } finally {
      _busyIds.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _delete(String id) async {
    if (_busyIds.contains(id)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('彻底删除归档对话？'),
        content: const Text('会从本机 DSH Go 的 Antigravity 列表中永久隐藏，之后不再显示；此操作不会改动 agy 保存的原始会话文件。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('彻底删除')),
        ],
      ),
    );
    if (ok != true || !_busyIds.add(id)) return;
    setState(() {});
    try {
      await ref.read(agentArchiveProvider.notifier).deleteForever(id);
      if (mounted) _toast('已从本机列表彻底隐藏');
    } finally {
      _busyIds.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final archive = ref.watch(agentArchiveProvider);
    final sessionsById = {for (final s in _sessions) s.id: s};
    final archived = archive.archived.toList()
      ..sort((a, b) {
        final ta = sessionsById[a]?.updatedAt ?? DateTime(0);
        final tb = sessionsById[b]?.updatedAt ?? DateTime(0);
        return tb.compareTo(ta);
      });
    final theme = Theme.of(context);
    return AppPage.list(
      title: '已归档对话',
      subtitle: Text(
        archived.isEmpty ? '只显示 Antigravity 会话；在历史会话中长按即可归档' : '共 ${archived.length} 条已归档 Antigravity 会话',
        style: theme.textTheme.bodySmall,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '归档后可在这里恢复；彻底删除会在本机 DSH Go 永久隐藏。',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded), tooltip: '刷新'),
            ],
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        if (!_loading && archived.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            child: Center(child: Text('暂无已归档对话', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          )
        else
          SettingsSection(
            children: [
              for (final id in archived)
                Builder(builder: (context) {
                  final session = sessionsById[id];
                  final title = session == null || session.title.isEmpty ? 'Antigravity 对话' : session.title;
                  final detail = session == null
                      ? id
                      : [
                          if (session.updatedAt != null) session.updatedAt!.toLocal().toString().substring(0, 16),
                          if (session.cwd.isNotEmpty) session.cwd,
                        ].join(' · ');
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                              if (detail.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                                ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _busyIds.contains(id) ? null : () => unawaited(_restore(id)),
                          child: const Text('恢复'),
                        ),
                        TextButton(
                          onPressed: _busyIds.contains(id) ? null : () => unawaited(_delete(id)),
                          child: const Text('彻底删除'),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}
