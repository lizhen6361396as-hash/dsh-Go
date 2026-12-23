import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_memory_store.dart';
import '../../state/eva_ui_state.dart';
import '../common/brief_notice.dart';
import '../shell/page_frame.dart';
import 'eva_theme.dart';

/// Transparent 3-layer memory (画像 / 情景 / 技能) + local SQLite FTS5
/// knowledge-base search & document management page (Blueprint P2).
class EvaMemoryPage extends ConsumerStatefulWidget {
  const EvaMemoryPage({super.key});

  @override
  ConsumerState<EvaMemoryPage> createState() => _EvaMemoryPageState();
}

class _EvaMemoryPageState extends ConsumerState<EvaMemoryPage> {
  final _searchController = TextEditingController();
  EvaMemoryLayer? _selectedLayer;
  EvaMemorySearchResult? _searchResult;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_runSearch);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_runSearch()));
  }

  @override
  void dispose() {
    _searchController.removeListener(_runSearch);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final res = await ref.read(evaMemoryProvider.notifier).search(
      _searchController.text,
      layer: _selectedLayer,
      limit: 60,
    );
    if (mounted) setState(() => _searchResult = res);
  }

  Future<void> _importDoc() async {
    if (_importing) return;
    setState(() => _importing = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final res = await ref.read(evaMemoryProvider.notifier).importLocalDocument();
      if (!mounted || res.cancelled) return;
      if (res.error != null) {
        messenger?.showBriefNotice(res.error!);
      } else {
        messenger?.showBriefNotice('已索引「${res.title}」（切分为 ${res.chunks} 条 FTS5 知识片段）');
        await _runSearch();
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openEditor({EvaMemoryEntry? editing}) async {
    final titleCtrl = TextEditingController(text: editing?.title ?? '');
    final contentCtrl = TextEditingController(text: editing?.content ?? '');
    final tagsCtrl = TextEditingController(text: editing?.tags ?? '');
    var layer = editing?.layer ?? _selectedLayer ?? EvaMemoryLayer.profile;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(editing == null ? '新增透明记忆' : '编辑记忆'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final l in EvaMemoryLayer.values)
                      ChoiceChip(
                        label: Text(l.label),
                        selected: layer == l,
                        onSelected: (_) => setLocal(() => layer = l),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: '标题', hintText: '例如：偏好简洁中文回复 / Flutter 打包要点'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(labelText: '标签（可选）', hintText: '空格或逗号分隔'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: contentCtrl,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(labelText: '记忆内容', hintText: '透明存储于本机 SQLite，随时可查可删'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (titleCtrl.text.trim().isEmpty || contentCtrl.text.trim().isEmpty) return;
                Navigator.of(ctx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      if (editing == null) {
        await ref.read(evaMemoryProvider.notifier).add(
          layer: layer,
          title: titleCtrl.text,
          content: contentCtrl.text,
          tags: tagsCtrl.text,
        );
      } else {
        await ref.read(evaMemoryProvider.notifier).updateEntry(
          id: editing.id,
          layer: layer,
          title: titleCtrl.text,
          content: contentCtrl.text,
          tags: tagsCtrl.text,
        );
      }
      await _runSearch();
    }
    titleCtrl.dispose();
    contentCtrl.dispose();
    tagsCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final memState = ref.watch(evaMemoryProvider);
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final result = _searchResult;
    final items = result?.items ?? memState.recent;

    return AppPage(
      title: '透明记忆与知识库',
      actions: [
        IconButton(
          tooltip: '导入本地文档 (.md/.txt)',
          onPressed: _importing ? null : () => unawaited(_importDoc()),
          icon: const Icon(Icons.upload_file_outlined),
        ),
        IconButton(
          tooltip: '新增记忆',
          onPressed: () => unawaited(_openEditor()),
          icon: const Icon(Icons.add_rounded),
        ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          unawaited(_runSearch());
                        },
                      ),
                hintText: '全文检索画像、情景、技能或本地文档…',
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(
                  memState.fts5Enabled ? Icons.bolt_rounded : Icons.storage_rounded,
                  size: 14,
                  color: tokens.accentPrimary,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${memState.fts5Enabled ? 'SQLite FTS5 全文索引' : 'SQLite 本地索引'} · 共 ${memState.totalCount} 条'
                    '${result != null && _searchController.text.trim().isNotEmpty ? ' · 命中 ${items.length} 条 (${result.elapsedMs} ms)' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tokens.textSecondary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('全部 (${memState.totalCount})'),
                    selected: _selectedLayer == null,
                    onSelected: (_) {
                      setState(() => _selectedLayer = null);
                      unawaited(_runSearch());
                    },
                  ),
                ),
                for (final l in EvaMemoryLayer.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('${l.label} (${memState.layerCounts[l] ?? 0})'),
                      selected: _selectedLayer == l,
                      onSelected: (_) {
                        setState(() => _selectedLayer = l);
                        unawaited(_runSearch());
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.psychology_outlined, size: 42, color: tokens.textMuted),
                          const SizedBox(height: 10),
                          Text(
                            _searchController.text.trim().isEmpty ? '还没有本地记忆或知识库文档' : '未匹配到相关条目',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '新增你的个人画像/经验，或导入本地 Markdown/TXT 文档建立毫秒级 FTS5 索引；聊天时将自动透明关联，随时可查可删。',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: () => unawaited(_openEditor()),
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('新增记忆'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _importing ? null : () => unawaited(_importDoc()),
                                icon: const Icon(Icons.upload_file_outlined, size: 18),
                                label: Text(_importing ? '索引中…' : '导入本地文档'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) {
                      final entry = items[i];
                      return RepaintBoundary(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: tokens.glassFill,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: tokens.hairline, width: 0.8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: tokens.accentPrimary.withValues(alpha: isDark ? 0.20 : 0.12),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      entry.layer.label,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.accentPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      entry.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '复制',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.copy_outlined, size: 17, color: tokens.textSecondary),
                                    onPressed: () {
                                      unawaited(Clipboard.setData(ClipboardData(text: '${entry.title}\n${entry.content}')));
                                      ScaffoldMessenger.maybeOf(context)?.showBriefNotice('已复制记忆内容');
                                    },
                                  ),
                                  IconButton(
                                    tooltip: '编辑',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.edit_outlined, size: 17, color: tokens.textSecondary),
                                    onPressed: () => unawaited(_openEditor(editing: entry)),
                                  ),
                                  IconButton(
                                    tooltip: '删除',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: tokens.semanticDanger),
                                    onPressed: () async {
                                      await ref.read(evaMemoryProvider.notifier).remove(entry.id);
                                      await _runSearch();
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                entry.content,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.8, height: 1.45, color: tokens.textSecondary),
                              ),
                              if (entry.tags.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '# ${entry.tags}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: tokens.textMuted),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
