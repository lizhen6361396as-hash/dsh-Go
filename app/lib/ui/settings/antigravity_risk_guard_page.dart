import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{};
}

/// 三号机「风控红线守护中心」的 Antigravity 版：Clash 固定节点、发前强拦截、
/// 并发熔断和 6 项自检。全部设置存在本机桥接的 ~/.dsh-go/antigravity-guard.json。
class AntigravityRiskGuardPage extends ConsumerStatefulWidget {
  const AntigravityRiskGuardPage({super.key});

  @override
  ConsumerState<AntigravityRiskGuardPage> createState() => _AntigravityRiskGuardPageState();
}

class _AntigravityRiskGuardPageState extends ConsumerState<AntigravityRiskGuardPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  Map<String, dynamic> _guard = const {};
  Map<String, dynamic> _clash = const {};
  Map<String, dynamic> _audit = const {};

  final _url = TextEditingController();
  final _secret = TextEditingController();
  final _node = TextEditingController();
  final _groups = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _url.dispose();
    _secret.dispose();
    _node.dispose();
    _groups.dispose();
    super.dispose();
  }

  AgentChannel? _openChannel() {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) return null;
    return connection.client.openAgentChannel();
  }

  Future<Object?> _requestOnce(String op, [Map<String, Object?> args = const {}]) async {
    final channel = _openChannel();
    if (channel == null) throw Exception('当前没有连接的主机');
    try {
      return await channel.request(op, args);
    } finally {
      await channel.dispose();
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final channel = _openChannel();
    if (channel == null) {
      setState(() {
        _loading = false;
        _error = '当前没有连接的主机';
      });
      return;
    }
    try {
      final guard = _asMap(await channel.request('antigravity-guard-settings', {}));
      final clash = _asMap(await channel.request('antigravity-clash-config', {}));
      final audit = _asMap(await channel.request('antigravity-risk-audit', {}));
      if (!mounted) return;
      setState(() {
        _guard = guard;
        _clash = clash;
        _audit = audit;
        _loading = false;
        _fillClashControllers(clash);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取风控状态失败：$e';
      });
    } finally {
      await channel.dispose();
    }
  }

  void _fillClashControllers(Map<String, dynamic> clash) {
    _url.text = (clash['controllerUrl'] ?? '').toString();
    _secret.text = (clash['secret'] ?? '').toString();
    _node.text = (clash['preferredNode'] ?? '').toString();
    final groups = clash['groups'];
    _groups.text = groups is List ? groups.join(', ') : '';
  }

  Future<void> _updateGuard({bool? strict, int? concurrent}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final args = <String, Object?>{};
      if (strict != null) args['strictNetworkGuard'] = strict;
      if (concurrent != null) args['maxConcurrentAgy'] = concurrent;
      final result = _asMap(await _requestOnce('antigravity-guard-settings', args));
      final audit = _asMap(await _requestOnce('antigravity-risk-audit'));
      if (!mounted) return;
      setState(() {
        _guard = result;
        _audit = audit;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '保存风控设置失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveClash() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = _asMap(await _requestOnce('antigravity-clash-config', {
        'controllerUrl': _url.text.trim(),
        'secret': _secret.text.trim(),
        'preferredNode': _node.text.trim(),
        'groups': _groups.text.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList(),
      }));
      final audit = _asMap(await _requestOnce('antigravity-risk-audit'));
      if (!mounted) return;
      setState(() {
        _clash = result;
        _audit = audit;
        _notice = 'Clash 配置已保存';
        _fillClashControllers(result);
      });
    } catch (e) {
      if (mounted) setState(() => _error = '保存 Clash 配置失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pinClash() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = _asMap(await _requestOnce('antigravity-clash-pin'));
      final audit = _asMap(await _requestOnce('antigravity-risk-audit'));
      if (!mounted) return;
      setState(() {
        _audit = audit;
        _notice = result['ok'] == true ? '已锁定节点：${result['note'] ?? ''}' : '锁节点失败：${result['note'] ?? '请检查 Clash 连接与节点名'}';
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Clash 锁节点失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final level = (_audit['level'] ?? 'warn').toString();
    final items = (_audit['items'] is List) ? (_audit['items'] as List) : const [];
    final running = _guard['runningAgy'] is num ? (_guard['runningAgy'] as num).toInt() : 0;
    final strict = _guard['strictNetworkGuard'] == true;
    final cap = _guard['maxConcurrentAgy'] is num ? (_guard['maxConcurrentAgy'] as num).toInt() : 2;
    final bannerText = _loading
        ? '正在执行 6 项风控红线实时自检…'
        : _error != null
        ? _error!
        : level == 'danger'
        ? '检测到风控红线告警，请按下方红项立即处理'
        : level == 'warn'
        ? '核心红线正常，部分可选护栏可进一步加强'
        : '全部 6 项风控红线守护正常';
    final bannerColor = level == 'danger'
        ? scheme.error
        : level == 'warn'
        ? scheme.tertiary
        : scheme.primary;

    return AppPage.list(
      title: '风控红线守护中心',
      subtitle: Text('Antigravity 专用 · 代理节点、发前强拦截与并发护栏', style: theme.textTheme.bodySmall),
      children: [
        if (_loading) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Text(
            bannerText,
            style: theme.textTheme.bodyMedium?.copyWith(color: _error != null || level == 'danger' ? scheme.error : bannerColor),
          ),
        ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(_notice!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary)),
          ),
        SettingsSection(
          title: '六项实时自检',
          children: [
            for (final raw in items)
              Builder(builder: (context) {
                final item = _asMap(raw);
                final status = (item['status'] ?? '').toString();
                final ok = status == 'ok';
                final warn = status == 'warn';
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        ok ? Icons.verified_outlined : warn ? Icons.warning_amber_rounded : Icons.error_outline_rounded,
                        size: 20,
                        color: ok ? scheme.primary : warn ? scheme.tertiary : scheme.error,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((item['title'] ?? '').toString(), style: theme.textTheme.bodyMedium),
                            const SizedBox(height: 2),
                            Text((item['detail'] ?? '').toString(), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
        SettingsSection(
          title: '守门设置',
          children: [
            SettingsSwitchTile(
              title: '发消息前强拦截',
              subtitle: 'Clash 断开或节点漂移时，直接阻止 Antigravity 发送',
              value: strict,
              onChanged: _busy ? null : (v) => unawaited(_updateGuard(strict: v)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(
                children: [
                  Expanded(child: Text('Antigravity 并发上限', style: theme.textTheme.bodyMedium)),
                  Text('运行中 $running 路', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final n in const [0, 1, 2, 3, 4, 5])
                    ChoiceChip(
                      label: Text(n == 0 ? '不限' : '$n 路'),
                      selected: cap == n,
                      onSelected: _busy ? null : (_) => unawaited(_updateGuard(concurrent: n)),
                    ),
                ],
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Clash 锁节点',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _url,
                decoration: const InputDecoration(labelText: '控制器地址', hintText: 'http://127.0.0.1:9090'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _secret,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Secret（可留空）'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _node,
                decoration: const InputDecoration(labelText: '目标节点', hintText: '美国635 中继 AI'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _groups,
                decoration: const InputDecoration(labelText: '策略组（逗号分隔）', hintText: '🤖AI服务, 🔰国外流量'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _pinClash,
                      child: Text(_busy ? '处理中…' : '保存并立即重锁'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(onPressed: _busy ? null : _saveClash, child: const Text('保存配置')),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: OutlinedButton.icon(
            onPressed: _loading || _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重新执行 6 项自检'),
          ),
        ),
      ],
    );
  }
}
