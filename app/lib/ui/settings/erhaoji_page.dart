import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter, HapticFeedback, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/antigravity_policy_state.dart';
import '../../state/app_lock_state.dart';
import '../../state/appearance_state.dart';
import '../../state/eva_ui_state.dart' show evaUiBuild;
import '../../state/wallpaper_state.dart';
import '../eva/eva_chat_bg_page.dart';
import '../remote/agents_page.dart';
import '../shell/page_frame.dart';
import 'antigravity_archive_page.dart';
import 'antigravity_quota_page.dart';
import 'antigravity_risk_guard_page.dart';
import 'antigravity_update_page.dart';
import 'settings_widgets.dart';
import 'system_access_page.dart';

class _AccentChoice {
  const _AccentChoice(this.label, this.color);
  final String label;
  final Color color;
}

const _accentChoices = [
  _AccentChoice('QQ 天蓝', Color(0xFF0099FF)),
  _AccentChoice('绫波冰蓝', Color(0xFF2AA9F0)),
  _AccentChoice('零号素白', Color(0xFF64748B)),
  _AccentChoice('绯红点缀', Color(0xFFF43F5E)),
  _AccentChoice('极客青绿', Color(0xFF10B981)),
];

const _wallpaperLight = 'assets/rei-wallpaper-light.jpg';
const _wallpaperDark = 'assets/rei-wallpaper-dark.jpg';

/// 从三号机带过来的外观、应用锁、审批策略与系统入口。
class ErhaojiPage extends ConsumerStatefulWidget {
  const ErhaojiPage({super.key});

  @override
  ConsumerState<ErhaojiPage> createState() => _ErhaojiPageState();
}

class _ErhaojiPageState extends ConsumerState<ErhaojiPage> {
  bool _wallpaperBusy = false;

  void _toast(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _applyAsset(String asset) async {
    if (_wallpaperBusy) return;
    setState(() => _wallpaperBusy = true);
    try {
      final data = await rootBundle.load(asset);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final problem = await ref.read(customWallpaperProvider.notifier).applyBytes(bytes);
      if (problem != null) _toast('这张壁纸没有用上');
    } catch (_) {
      _toast('这张壁纸没有用上');
    } finally {
      if (mounted) setState(() => _wallpaperBusy = false);
    }
  }

  Future<void> _chooseWallpaper() async {
    if (_wallpaperBusy) return;
    setState(() => _wallpaperBusy = true);
    try {
      final problem = await ref.read(customWallpaperProvider.notifier).choose();
      if (problem != null) _toast('没有选到可用的图片');
    } finally {
      if (mounted) setState(() => _wallpaperBusy = false);
    }
  }

  Future<void> _editPin() async {
    final next = await showDialog<String>(
      context: context,
      builder: (_) => const _EditPinDialog(),
    );
    if (next == null) return;
    final ok = await ref.read(appLockProvider.notifier).setPin(next);
    if (mounted) _toast(ok ? '应用锁密码已更新' : '密码需要是 4 位数字');
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(appearanceProvider);
    final wallpaper = ref.watch(customWallpaperProvider).value;
    final policy = ref.watch(antigravityPolicyProvider);
    final lock = ref.watch(appLockProvider);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final tone = wallpaper?.toneFor(brightness) ?? 0.2;
    final visible = ((1 - tone) * 100).round().clamp(0, 100);
    final selectedVisible = wallpaper != null && wallpaper.on;

    return AppPage.list(
      title: 'Antigravity 控制中心',
      subtitle: Text(
        evaUiBuild ? '应用锁 · 免审批策略 · 风控守护 · 归档 · 配额与更新' : '仅 Antigravity：外观、应用锁、审批、风控、归档与更新',
        style: theme.textTheme.bodySmall,
      ),
      children: [
        if (!evaUiBuild) ...[
          SettingsSection(
            title: '强调色',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    for (final a in _accentChoices)
                      _AccentDot(
                        choice: a,
                        selected:
                            appearance.source == AccentSource.custom && appearance.customColor == a.color.toARGB32(),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(ref.read(appearanceProvider.notifier).selectCustom(a.color.toARGB32()));
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          SettingsSection(
            title: '聊天壁纸',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: _WallpaperThumb(
                        label: '晨光白',
                        asset: _wallpaperLight,
                        busy: _wallpaperBusy,
                        onTap: () => _applyAsset(_wallpaperLight),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _WallpaperThumb(
                        label: '月夜蓝',
                        asset: _wallpaperDark,
                        busy: _wallpaperBusy,
                        onTap: () => _applyAsset(_wallpaperDark),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SimpleWallpaperButton(
                        label: '纯色',
                        icon: Icons.palette_outlined,
                        selected: !selectedVisible,
                        onTap: () => unawaited(ref.read(customWallpaperProvider.notifier).use(false)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SimpleWallpaperButton(
                        label: '相册选图',
                        icon: Icons.add_photo_alternate_outlined,
                        onTap: _chooseWallpaper,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    Text('壁纸可见度', style: theme.textTheme.bodyMedium),
                    const Spacer(),
                    Text('$visible%', style: theme.textTheme.labelMedium),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                child: Slider(
                  value: visible.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  label: '$visible%',
                  onChanged: selectedVisible
                      ? (v) => unawaited(
                          ref.read(customWallpaperProvider.notifier).setTone(brightness, 1 - v / 100),
                        )
                      : null,
                ),
              ),
              SettingsTile(
                title: '跟随昼夜',
                subtitle: '按当前深浅主题一键应用晨光白或月夜蓝',
                onTap: _wallpaperBusy
                    ? null
                    : () => _applyAsset(brightness == Brightness.dark ? _wallpaperDark : _wallpaperLight),
              ),
            ],
          ),
        ],
        SettingsSection(
          title: '应用锁',
          children: [
            SettingsSwitchTile(
              title: '应用锁',
              subtitle: lock.enabled ? '已开启 · 每次回到 App 时验证 4 位数字密码' : '未开启 · 开启后回到 App 时需验证 4 位数字密码',
              value: lock.enabled,
              onChanged: (v) => unawaited(ref.read(appLockProvider.notifier).setEnabled(v)),
            ),
            Row(
              children: [
                const SizedBox(width: 16),
                TextButton(onPressed: _editPin, child: const Text('修改密码')),
                TextButton(
                  onPressed: lock.enabled ? () => ref.read(appLockProvider.notifier).lockNow() : null,
                  child: const Text('立即锁定'),
                ),
              ],
            ),
          ],
        ),
        SettingsSection(
          title: '审批策略',
          children: [
            SettingsSwitchTile(
              title: '全自动模式免弹窗',
              subtitle: 'Antigravity 处于 auto / bypassPermissions / yolo 模式时不弹确认',
              value: policy.autoApproveInAutoMode,
              onChanged: (v) => unawaited(
                ref.read(antigravityPolicyProvider.notifier).setAutoApproveInAutoMode(v),
              ),
            ),
            SettingsSwitchTile(
              title: '全局免审批（所有模式）',
              subtitle: 'Antigravity 会话的工具与命令请求全部自动放行',
              value: policy.globalAutoApprove,
              onChanged: (v) => unawaited(
                ref.read(antigravityPolicyProvider.notifier).setGlobalAutoApprove(v),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: '功能',
          children: [
            SettingsTile(
              title: '风控红线守护中心',
              subtitle: '未开 Clash 或未锁定美国635 中继 AI 时禁止启动/使用；蜂巢硬锁 1 路，手动单聊默认 1 路（最高 2 路）',
              onTap: () => _push(const AntigravityRiskGuardPage()),
            ),
            SettingsTile(
              title: '已归档对话',
              subtitle: 'Antigravity 归档会话，支持恢复或彻底删除',
              onTap: () => _push(const AntigravityArchivePage()),
            ),
            SettingsTile(
              title: '配额手动查询',
              subtitle: '官方 agy usage，按需单次查询',
              onTap: () => _push(const AntigravityQuotaPage()),
            ),
            SettingsTile(
              title: '检查更新',
              subtitle: evaUiBuild ? '核心版本、Antigravity / agy 与插件自检' : 'DSH Go 安装包、Antigravity / agy 与插件自检',
              onTap: () => _push(const AntigravityUpdatePage()),
            ),
            SettingsTile(
              title: '原生系统管理',
              subtitle: '手机访问、权限、无障碍与 Agent 登录',
              onTap: () => _push(const _NativeSystemPage()),
            ),
            if (evaUiBuild)
              SettingsTile(
                title: '对话背景设置',
                subtitle: '自定义对话室壁纸、预设图集、可见度与气泡透明度',
                onTap: () => _push(const EvaChatBgPage()),
              )
            else
              SettingsTile(
                title: '切回原版 DSH Go 界面',
                subtitle: '回到普通对话页，贰号机控制中心仍可从 Antigravity 设置再进',
                onTap: () => Navigator.of(context).popUntil((route) => route.isFirst),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

class _AccentDot extends StatelessWidget {
  const _AccentDot({required this.choice, required this.selected, required this.onTap});

  final _AccentChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 60,
        child: Column(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: choice.color,
                shape: BoxShape.circle,
                border: Border.all(color: selected ? scheme.onSurface : Colors.transparent, width: 2.2),
              ),
              child: selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 15) : null,
            ),
            const SizedBox(height: 4),
            Text(choice.label, textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _WallpaperThumb extends StatelessWidget {
  const _WallpaperThumb({required this.label, required this.asset, required this.busy, required this.onTap});

  final String label;
  final String asset;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            AspectRatio(
              aspectRatio: 0.72,
              child: Image.asset(asset, fit: BoxFit.cover),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 4),
              color: Colors.black45,
              child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditPinDialog extends StatefulWidget {
  const _EditPinDialog();

  @override
  State<_EditPinDialog> createState() => _EditPinDialogState();
}

class _EditPinDialogState extends State<_EditPinDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_ctrl.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('修改应用锁密码'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        maxLength: 4,
        obscureText: true,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(labelText: '输入新的 4 位数字密码', counterText: ''),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        TextButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

class _SimpleWallpaperButton extends StatelessWidget {
  const _SimpleWallpaperButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
    return GestureDetector(
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: 0.72,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer.withValues(alpha: 0.45) : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 1.8 : 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: fg),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _NativeSystemPage extends ConsumerWidget {
  const _NativeSystemPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppPage.list(
      title: '原生系统管理',
      children: [
        SettingsSection(
          title: '系统与权限',
          children: [
            SettingsTile(
              title: '系统访问与权限',
              subtitle: '存储、权限与手机访问',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SystemAccessPage())),
            ),
            SettingsTile(
              title: 'Agent 登录与账号',
              subtitle: 'Antigravity / Claude / Codex 等',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentsPage())),
            ),
            SettingsTile(
              title: 'Clash 锁节点',
              subtitle: '锁定美国635 中继 AI 与目标策略组',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AntigravityRiskGuardPage())),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
