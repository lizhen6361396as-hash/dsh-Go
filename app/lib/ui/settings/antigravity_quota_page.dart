import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

class _QuotaBucket {
  const _QuotaBucket({
    required this.label,
    required this.remainingFraction,
    this.resetAt,
    this.description,
  });

  final String label;
  final double remainingFraction;
  final DateTime? resetAt;
  final String? description;
}

class _QuotaGroup {
  const _QuotaGroup({
    required this.name,
    required this.buckets,
    this.description,
  });

  final String name;
  final String? description;
  final List<_QuotaBucket> buckets;
}

/// Antigravity 的配额只在用户点按时查询一次；没有自动轮询。
class AntigravityQuotaPage extends ConsumerStatefulWidget {
  const AntigravityQuotaPage({super.key});

  @override
  ConsumerState<AntigravityQuotaPage> createState() => _AntigravityQuotaPageState();
}

class _AntigravityQuotaPageState extends ConsumerState<AntigravityQuotaPage> {
  bool _busy = false;
  bool _cached = false;
  bool _showRaw = false;
  DateTime? _queriedAt;
  String? _error;
  String? _rawJson;
  List<_QuotaGroup> _groups = const [];

  static String _pad2(int n) => n.toString().padLeft(2, '0');

  static String _windowLabel(String window, String fallbackName) {
    switch (window.toLowerCase()) {
      case '5h':
        return '5 小时窗口剩余';
      case 'weekly':
        return '每周额度剩余';
      default:
        return fallbackName.isNotEmpty ? fallbackName : '额度剩余';
    }
  }

  static List<_QuotaGroup> _parseGroups(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final command = decoded['command'];
      if (command is! Map) return const [];
      final data = command['data'];
      if (data is! Map) return const [];
      final rawGroups = data['groups'];
      if (rawGroups is! List) return const [];
      final groups = <_QuotaGroup>[];
      for (final g in rawGroups) {
        if (g is! Map) continue;
        final name = (g['name'] ?? '').toString().trim();
        final desc = (g['description'] ?? '').toString().trim();
        final rawBuckets = g['buckets'];
        if (rawBuckets is! List) continue;
        final buckets = <_QuotaBucket>[];
        for (final b in rawBuckets) {
          if (b is! Map) continue;
          final fracRaw = b['remaining_fraction'];
          if (fracRaw is! num) continue;
          final window = (b['window'] ?? '').toString().trim();
          final bName = (b['name'] ?? '').toString().trim();
          final bDesc = (b['description'] ?? '').toString().trim();
          final resetRaw = (b['reset_time'] ?? '').toString().trim();
          final resetAt = resetRaw.isEmpty ? null : DateTime.tryParse(resetRaw)?.toLocal();
          buckets.add(
            _QuotaBucket(
              label: _windowLabel(window, bName),
              remainingFraction: fracRaw.toDouble().clamp(0.0, 1.0),
              resetAt: resetAt,
              description: bDesc.isEmpty ? null : bDesc,
            ),
          );
        }
        if (buckets.isNotEmpty) {
          groups.add(
            _QuotaGroup(
              name: name.isEmpty ? '模型分组' : name,
              description: desc.isEmpty ? null : desc,
              buckets: buckets,
            ),
          );
        }
      }
      return groups;
    } catch (_) {
      return const [];
    }
  }

  static String _formatReset(DateTime? resetAt) {
    if (resetAt == null) return '满额或尚未开始重置计时';
    final stamp = '${_pad2(resetAt.month)}-${_pad2(resetAt.day)} ${_pad2(resetAt.hour)}:${_pad2(resetAt.minute)}';
    final diff = resetAt.difference(DateTime.now());
    if (diff.isNegative || diff.inMinutes < 1) return '即将刷新（$stamp）';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    final countdown = days > 0
        ? '$days 天 $hours 小时后重置'
        : hours > 0
        ? '$hours 小时 $minutes 分钟后重置'
        : '$minutes 分钟后重置';
    return '$countdown · $stamp';
  }

  Future<void> _query() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final connection = ref.read(activeConnectionProvider).value;
    final channel = connection?.client.openAgentChannel();
    if (channel == null) {
      setState(() {
        _busy = false;
        _error = '当前没有连接的主机，无法查询 Antigravity 配额。';
      });
      return;
    }
    try {
      final raw = await channel.request('agy-usage', {}, timeout: const Duration(seconds: 45));
      final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final ok = map['ok'] == true;
      final cached = map['cached'] == true;
      if (!ok) {
        final err = (map['error'] ?? '查询失败').toString();
        if (!mounted) return;
        setState(() {
          _cached = cached;
          _error = err;
        });
        return;
      }
      final text = (map['output'] ?? '').toString();
      var pretty = text;
      if (text.trim().isNotEmpty) {
        try {
          pretty = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
        } catch (_) {}
      }
      final parsed = _parseGroups(text);
      if (!mounted) return;
      setState(() {
        _cached = cached;
        _queriedAt = DateTime.now();
        _rawJson = pretty;
        _groups = parsed;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '查询失败：$e');
    } finally {
      await channel.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final timeText = _queriedAt == null
        ? null
        : '${_pad2(_queriedAt!.hour)}:${_pad2(_queriedAt!.minute)}:${_pad2(_queriedAt!.second)}';

    return AppPage.list(
      title: '配额手动查询',
      subtitle: Text('按需执行官方 agy usage --json · 零后台轮询', style: theme.textTheme.bodySmall),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            '仅在点按下方按钮时执行单次配额查询；成功结果内置 60 秒防连点冷却，失败后可随时重试。',
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.icon(
            onPressed: _busy ? null : _query,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.data_usage_rounded, size: 18),
            label: Text(_busy ? '正在查询…' : '手动发送单次配额查询'),
          ),
        ),
        if (_cached || timeText != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Text(
              [
                if (timeText != null) '查询时间 $timeText',
                if (_cached) '60 秒冷却内，展示上次结果',
              ].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        if (_error != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer, height: 1.45),
            ),
          ),
        const SizedBox(height: 14),
        if (_groups.isNotEmpty) ...[
          for (final group in _groups)
            SettingsSection(
              title: group.name,
              children: [
                if (group.description != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: Text(
                      group.description!,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                for (final bucket in group.buckets)
                  _QuotaBucketRow(bucket: bucket, resetText: _formatReset(bucket.resetAt)),
              ],
            ),
          if (_rawJson != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showRaw = !_showRaw),
                  icon: Icon(_showRaw ? Icons.expand_less_rounded : Icons.code_rounded, size: 18),
                  label: Text(_showRaw ? '收起原始 JSON' : '查看原始 JSON'),
                ),
              ),
            ),
        ],
        if (_rawJson == null && _error == null && !_busy)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              '尚未查询配额。\n点击上方按钮后，这里会展示各模型组的 5 小时窗口与每周剩余额度。',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
            ),
          ),
        if (_rawJson != null && (_groups.isEmpty || _showRaw))
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            padding: const EdgeInsets.all(14),
            constraints: const BoxConstraints(minHeight: 140),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(
              _rawJson!,
              style: TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.45, color: scheme.onSurface),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _QuotaBucketRow extends StatelessWidget {
  const _QuotaBucketRow({required this.bucket, required this.resetText});

  final _QuotaBucket bucket;
  final String resetText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pct = (bucket.remainingFraction * 100).round().clamp(0, 100);
    final barColor = bucket.remainingFraction >= 0.5
        ? scheme.primary
        : bucket.remainingFraction >= 0.2
        ? scheme.tertiary
        : scheme.error;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(bucket.label, style: theme.textTheme.bodyMedium)),
              Text(
                '$pct%',
                style: theme.textTheme.titleSmall?.copyWith(color: barColor, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: bucket.remainingFraction,
              minHeight: 8,
              color: barColor,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            resetText,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
