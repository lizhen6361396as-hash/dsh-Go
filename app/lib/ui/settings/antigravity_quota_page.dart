import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../shell/page_frame.dart';

/// Antigravity 的配额只在用户点按时查询一次；没有自动轮询。
class AntigravityQuotaPage extends ConsumerStatefulWidget {
  const AntigravityQuotaPage({super.key});

  @override
  ConsumerState<AntigravityQuotaPage> createState() => _AntigravityQuotaPageState();
}

class _AntigravityQuotaPageState extends ConsumerState<AntigravityQuotaPage> {
  bool _busy = false;
  String _result = '尚未发送查询请求。\n\n只在你点下方按钮时，执行一次官方 agy usage --json；不会自动轮询。';

  Future<void> _query() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = '正在执行单次 agy usage 查询…';
    });
    final connection = ref.read(activeConnectionProvider).value;
    final channel = connection?.client.openAgentChannel();
    if (channel == null) {
      setState(() {
        _busy = false;
        _result = '当前没有连接的主机，无法查询 Antigravity 配额。';
      });
      return;
    }
    try {
      final raw = await channel.request('agy-usage', {}, timeout: const Duration(seconds: 45));
      final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final ok = map['ok'] == true;
      final text = ok ? (map['output'] ?? '').toString() : (map['error'] ?? '查询失败').toString();
      var shown = text;
      if (ok && text.trim().isNotEmpty) {
        try {
          shown = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _result = (map['cached'] == true ? '[60 秒内已查询过，显示上次结果]\n\n' : '') + shown;
      });
    } catch (e) {
      if (mounted) setState(() => _result = '查询失败：$e');
    } finally {
      await channel.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppPage.list(
      title: '配额手动查询',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            '仅点击下方按钮时，通过官方 agy usage --json 查询一次 Antigravity 配额；内置 60 秒防连点冷却，不后台轮询。',
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton(
            onPressed: _busy ? null : _query,
            child: Text(_busy ? '正在查询…' : '手动发送单次配额查询'),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          padding: const EdgeInsets.all(14),
          constraints: const BoxConstraints(minHeight: 180),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: SelectableText(
            _result,
            style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.5, color: scheme.onSurface),
          ),
        ),
      ],
    );
  }
}
