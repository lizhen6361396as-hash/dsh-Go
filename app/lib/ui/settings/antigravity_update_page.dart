import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/agent_backend_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/app_info.dart';
import '../plugins/plugins_screen.dart';
import '../shell/page_frame.dart';
import 'about_page.dart';
import 'settings_widgets.dart';

/// Antigravity 专用的手动自检：DSH Go 安装包、Antigravity/agy (ACP)、插件。
class AntigravityUpdatePage extends ConsumerStatefulWidget {
  const AntigravityUpdatePage({super.key});

  @override
  ConsumerState<AntigravityUpdatePage> createState() => _AntigravityUpdatePageState();
}

class _AntigravityUpdatePageState extends ConsumerState<AntigravityUpdatePage> {
  String? _message;

  Future<void> _refresh() async {
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
    if (mounted) setState(() => _message = '已请求重新检测 Antigravity (agy) 状态');
  }

  Future<void> _install(dynamic backend) async {
    setState(() => _message = null);
    final failure = await ref.read(agentInstallsProvider.notifier).install(backend);
    if (mounted) setState(() => _message = failure == null ? 'Antigravity (agy) 已更新/安装完成' : '更新失败：$failure');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final snapshot = ref.watch(agentBackendsProvider);
    final backend = snapshot.value?.backends.where((b) => b.id == 'acp:agy').firstOrNull;
    final installs = ref.watch(agentInstallsProvider);
    final progress = backend == null ? null : installs[backend.id];
    final installed = backend?.installed == true;
    final version = backend?.version;
    final installVersion = backend?.installVersion;
    final hasUpdate = installed && installVersion != null && version != null && installVersion != version;
    final state = backend == null
        ? (snapshot.isLoading ? '正在检测…' : '未检测到 Antigravity')
        : installed
        ? '已安装${version == null ? '' : ' v$version'}${backend!.stale ? '（版本过旧）' : hasUpdate ? '（可更新到 v$installVersion）' : ' · 最新'}'
        : '未安装${installVersion == null ? '' : '（可安装 v$installVersion）'}';

    return AppPage.list(
      title: '检查更新',
      subtitle: Text('Antigravity 手动自检 · 不后台静默轮询', style: theme.textTheme.bodySmall),
      children: [
        if (_message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(_message!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary)),
          ),
        SettingsSection(
          title: 'DSH Go 安装包',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text('当前版本 ${AppInfo.displayVersion}', style: theme.textTheme.bodyMedium),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutPage())),
                    child: const Text('打开更新页'),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Antigravity / agy (ACP)',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Text(state, style: theme.textTheme.bodyMedium),
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(progress.isEmpty ? '正在安装/更新…' : progress, style: theme.textTheme.bodySmall),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: snapshot.isLoading ? null : _refresh,
                    child: const Text('重新检测'),
                  ),
                  if (backend != null && installVersion != null)
                    FilledButton(
                      onPressed: progress != null ? null : () => unawaited(_install(backend)),
                      child: Text(progress != null ? '处理中…' : installed ? '更新 Antigravity' : '安装 Antigravity'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '更新/安装只使用官方 agy 发布产物；完成后会重新检测状态。',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: '插件',
          children: [
            SettingsTile(
              title: 'DSH Go 插件',
              subtitle: '查看已安装插件、连接器与插件市场',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PluginsScreen())),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
