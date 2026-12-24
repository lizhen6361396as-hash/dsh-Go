import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/eva_ui_state.dart' show evaUiBuild;
import '../eva/eva_theme.dart';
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

  Future<T> _withChannel<T>(Future<T> Function(AgentChannel channel) action) async {
    final channel = _openChannel();
    if (channel == null) throw Exception('当前没有连接的主机');
    try {
      return await action(channel);
    } finally {
      await channel.dispose();
    }
  }

  List<String> _parseGroups() => _groups.text
      .split(RegExp(r'[,，\n\r]+'))
      .map((x) => x.trim())
      .where((x) => x.isNotEmpty)
      .toList();

  Map<String, Object?> _clashPayload() => {
    'controllerUrl': _url.text.trim(),
    'secret': _secret.text.trim(),
    'preferredNode': _node.text.trim(),
    'groups': _parseGroups(),
  };

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
      _notice = null;
    });
    try {
      final results = await _withChannel(
        (channel) => Future.wait<Object?>([
          channel.request('antigravity-guard-settings', {}),
          channel.request('antigravity-clash-config', {}),
          channel.request('antigravity-risk-audit', {}),
        ]),
      );
      final guard = _asMap(results[0]);
      final clash = _asMap(results[1]);
      final audit = _asMap(results[2]);
      if (!mounted) return;
      setState(() {
        _guard = guard;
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
      final (result, audit) = await _withChannel((channel) async {
        final nextGuard = _asMap(await channel.request('antigravity-guard-settings', args));
        final nextAudit = _asMap(await channel.request('antigravity-risk-audit', {}));
        return (nextGuard, nextAudit);
      });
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
      final (result, audit) = await _withChannel((channel) async {
        final saved = _asMap(await channel.request('antigravity-clash-config', _clashPayload()));
        final nextAudit = _asMap(await channel.request('antigravity-risk-audit', {}));
        return (saved, nextAudit);
      });
      if (!mounted) return;
      setState(() {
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
      final (saved, result, audit) = await _withChannel((channel) async {
        final nextClash = _asMap(await channel.request('antigravity-clash-config', _clashPayload()));
        final pinResult = _asMap(await channel.request('antigravity-clash-pin', {}));
        final nextAudit = _asMap(await channel.request('antigravity-risk-audit', {}));
        return (nextClash, pinResult, nextAudit);
      });
      if (!mounted) return;
      setState(() {
        _fillClashControllers(saved);
        _audit = audit;
        _notice = result['ok'] == true
            ? '配置已保存并锁定节点：${result['note'] ?? ''}'
            : '配置已保存，但锁节点失败：${result['note'] ?? '请检查 Clash 连接与节点名'}';
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Clash 保存并锁节点失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = evaUiBuild ? EvaThemeTokens.of(context) : null;
    final level = (_audit['level'] ?? 'warn').toString();
    final items = (_audit['items'] is List) ? (_audit['items'] as List) : const [];
    final okCount = items.where((raw) => (_asMap(raw)['status'] ?? '') == 'ok').length;
    final score = items.isEmpty ? (level == 'ok' ? 100 : 85) : ((okCount * 100) / items.length).round();
    final running = _guard['runningAgy'] is num ? (_guard['runningAgy'] as num).toInt() : 0;
    final cap = _guard['maxConcurrentAgy'] is num ? (_guard['maxConcurrentAgy'] as num).toInt() : 1;
    final statusBadgeLabel = _loading
        ? 'CHECK'
        : _error != null || level == 'danger'
        ? 'ALERT'
        : level == 'warn'
        ? 'GUARD'
        : 'SAFE';
    final bannerText = _loading
        ? '正在执行 6 项风控红线实时自检…'
        : _error != null
        ? _error!
        : level == 'danger'
        ? '检测到风控红线告警，请按下方红项立即处理'
        : level == 'warn'
        ? '核心红线正常，部分可选护栏可进一步加强'
        : '全部 6 项风控红线守护正常';
    final statusColor = _error != null || level == 'danger'
        ? (tokens?.semanticDanger ?? scheme.error)
        : level == 'warn'
        ? (tokens?.semanticWarning ?? scheme.tertiary)
        : (tokens?.semanticSuccess ?? scheme.primary);

    return AppPage.list(
      title: evaUiBuild ? '風控守護' : '风控红线守护中心',
      subtitle: Text('Antigravity 专用 · 代理节点、发前强拦截与并发护栏', style: theme.textTheme.bodySmall),
      children: [
        if (_loading) const LinearProgressIndicator(),
        if (tokens != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              decoration: BoxDecoration(
                color: tokens.isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: tokens.isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : const Color(0xFF1A1C22).withValues(alpha: 0.10),
                  width: 0.9,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: statusColor.withValues(alpha: 0.35), width: 0.8),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _loading ? '--' : '$score',
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.0,
                            color: statusColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusBadgeLabel,
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bannerText,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _error != null || level == 'danger' ? statusColor : tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '当前并发 $running / $cap 路 · 指挥部永久硬锁 1 路',
                          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '重新自检',
                    onPressed: _loading || _busy ? null : _refresh,
                    icon: Icon(Icons.refresh_rounded, size: 20, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Text(
              bannerText,
              style: theme.textTheme.bodyMedium?.copyWith(color: _error != null || level == 'danger' ? scheme.error : statusColor),
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(_notice!, style: theme.textTheme.bodySmall?.copyWith(color: statusColor)),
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
              title: '强制锁定 Clash 节点（默认关闭）',
              subtitle: (_guard['strictNetworkGuard'] == true)
                  ? '已开启强拦截：未开启 Clash 或未命中目标节点时禁止启动与发送'
                  : '当前为提醒模式：检测到代理或节点不对仅弹窗提示，点击确认即可继续',
              value: _guard['strictNetworkGuard'] == true,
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
                  ChoiceChip(
                    label: const Text('1 路（默认合规）'),
                    selected: cap == 1,
                    onSelected: _busy || cap == 1 ? null : (_) => unawaited(_updateGuard(concurrent: 1)),
                  ),
                  ChoiceChip(
                    label: const Text('2 路（手动单聊并行）'),
                    selected: cap == 2,
                    onSelected: _busy || cap == 2 ? null : (_) => unawaited(_updateGuard(concurrent: 2)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '默认 1 路合规单并发；蜂巢多 Agent 自动协作永久硬锁 1 路。正常手动单聊最高可调至 2 路（硬顶 2 路，第 3 路及以上请交由 DeepSeek / OpenCode 等渠道并行）。',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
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
                decoration: const InputDecoration(labelText: '策略组（支持中英文逗号分隔）', hintText: '🤖AI服务, 🔰国外流量'),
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
