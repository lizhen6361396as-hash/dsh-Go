import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../launch/launch_import.dart';
import '../../state/eva_ui_state.dart';
import '../common/brief_notice.dart';
import '../settings/settings_widgets.dart';
import 'eva_visuals.dart';

Future<Directory> _evaPortraitDirectory() async {
  final base = await getApplicationSupportDirectory();
  return Directory('${base.path}/eva_portraits').create(recursive: true);
}

/// Appearance → EVA Agent section. Provides EVA/Standard dual-mode switch,
/// 3 built-in Rebuild personas, `.evapack` offline Xinghui importer, single
/// portrait override, Focus Reading toggle, and eye-care/motion controls.
class EvaAppearanceSection extends ConsumerStatefulWidget {
  const EvaAppearanceSection({super.key});

  @override
  ConsumerState<EvaAppearanceSection> createState() => _EvaAppearanceSectionState();
}

class _EvaAppearanceSectionState extends ConsumerState<EvaAppearanceSection> {
  bool _importingPortrait = false;
  bool _importingPack = false;

  Future<void> _importEvaPack() async {
    if (_importingPack) return;
    setState(() => _importingPack = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final result = await ref.read(evaUiProvider.notifier).importEvaPack();
      if (!mounted || result.cancelled) return;
      if (result.ok && result.pack != null) {
        messenger?.showBriefNotice('已装载 .evapack：${result.pack!.name}（${result.pack!.assetSummary}）');
      } else if (result.error != null) {
        messenger?.showBriefNotice(result.error!);
      }
    } finally {
      if (mounted) setState(() => _importingPack = false);
    }
  }

  Future<void> _copyXinghuiSpec(EvaCharacter character) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: EvaPackRepository.xinghuiPromptTemplate(character)));
    if (mounted) messenger?.showBriefNotice('已复制星绘 .evapack 制作提示词与清单规范');
  }

  Future<void> _pickCustomPortrait() async {
    if (_importingPortrait) return;
    setState(() => _importingPortrait = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final previousPath = ref.read(evaUiProvider).customPortraitPath;
    try {
      const limit = 15 * 1024 * 1024;
      final importer = LaunchImport(
        directory: _evaPortraitDirectory,
        maxBytes: limit,
        pictureLimit: limit,
        videos: false,
        action: 'eva_portrait',
      );
      final (picked, problem) = await importer.pick();
      if (!mounted) return;
      if (picked != null) {
        await ref.read(evaUiProvider.notifier).setCustomPortraitPath(picked.path);
        if (previousPath != null && previousPath != picked.path) {
          try {
            final old = File(previousPath);
            if (old.existsSync()) await old.delete();
          } catch (_) {}
        }
        messenger?.showBriefNotice('已导入自定义角色立绘');
      } else if (problem != null && problem != LaunchImportProblem.cancelled) {
        final msg = switch (problem) {
          LaunchImportProblem.tooLarge || LaunchImportProblem.overLimit => '图片超过 15 MB 上限，请换一张轻一点的立绘',
          LaunchImportProblem.unsupported => '仅支持 PNG / JPG / WebP / GIF 图片格式',
          LaunchImportProblem.unreadable => '图片无法解码，请重新选择',
          LaunchImportProblem.unavailable => '当前设备暂不支持系统图片选择器',
          LaunchImportProblem.cancelled => '',
        };
        if (msg.isNotEmpty) messenger?.showBriefNotice(msg);
      }
    } finally {
      if (mounted) setState(() => _importingPortrait = false);
    }
  }

  Future<void> _clearCustomPortrait() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final oldPath = ref.read(evaUiProvider).customPortraitPath;
    await ref.read(evaUiProvider.notifier).setCustomPortraitPath(null);
    if (oldPath != null && oldPath.isNotEmpty) {
      try {
        final f = File(oldPath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
    if (mounted) messenger?.showBriefNotice('已恢复内置角色动漫立绘');
  }

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final state = ref.watch(evaUiProvider);
    final controller = ref.read(evaUiProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    final activePack = state.activePack;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsSection(
          title: 'EVA 双模式',
          children: [
            SettingsSegmentTile<EvaUiMode>(
              title: '界面模式',
              subtitle: state.isEva
                  ? 'EVA 视觉（全局主题色联动 + 3 Tab 极简壳 · ${activePack?.name ?? _shortName(state.character)}）'
                  : '标准界面：彻底隐藏 EVA 装饰层与底栏，回归原版配色',
              segments: const [
                PillSegment(EvaUiMode.eva, 'EVA 视觉'),
                PillSegment(EvaUiMode.standard, '标准'),
              ],
              selected: state.mode,
              onChanged: (mode) => unawaited(controller.setMode(mode)),
            ),
            if (state.isEva)
              SettingsSwitchTile(
                icon: Icons.chrome_reader_mode_outlined,
                title: '专注阅读模式',
                subtitle: '一键临时归零背景壁纸与动效，进入极净护眼读代码/长文模式',
                value: state.focusReading,
                onChanged: controller.setFocusReading,
              ),
          ],
        ),
        if (state.isEva) ...[
          SettingsSection(
            title: 'EVA 角色主题（全 App 色彩同步）',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final stackCards = constraints.maxWidth < 300 || textScale >= 1.25;
                    if (stackCards) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, c) in EvaCharacter.values.indexed) ...[
                            if (i > 0) const SizedBox(height: 8),
                            EvaCharacterPreviewCard(
                              character: c,
                              selected: activePack == null && state.character == c,
                              isDark: isDark,
                              compactHorizontal: true,
                              onTap: () => unawaited(controller.setCharacter(c)),
                            ),
                          ],
                        ],
                      );
                    }
                    return Row(
                      children: [
                        for (final (i, c) in EvaCharacter.values.indexed) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(
                            child: EvaCharacterPreviewCard(
                              character: c,
                              selected: activePack == null && state.character == c,
                              isDark: isDark,
                              onTap: () => unawaited(controller.setCharacter(c)),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          SettingsSection(
            title: '星绘 .evapack 动漫素材工坊',
            children: [
              SettingsTile(
                icon: Icons.inventory_2_outlined,
                title: '导入 .evapack 主题包',
                subtitle: '支持昼夜场景、欢迎立绘、8 态情绪差分与自定义色板（单包 <= 8 MB）',
                value: Text(_importingPack ? '解包中…' : '选择文件'),
                onTap: _importingPack ? null : () => unawaited(_importEvaPack()),
              ),
              SettingsTile(
                icon: Icons.content_copy_outlined,
                title: '复制星绘统一画风提示词与规范',
                subtitle: '一键复制当前角色的星绘出图安全区规范与 manifest.json 模板',
                onTap: () => unawaited(_copyXinghuiSpec(state.character)),
              ),
              for (final pack in state.installedPacks)
                SettingsTile(
                  icon: activePack?.id == pack.id ? Icons.check_circle_rounded : Icons.folder_zip_outlined,
                  title: pack.name,
                  subtitle: '${pack.assetSummary} · ${(pack.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                  value: Text(activePack?.id == pack.id ? '使用中' : '启用'),
                  onTap: () => unawaited(controller.setActivePack(activePack?.id == pack.id ? null : pack.id)),
                  trailing: IconButton(
                    tooltip: '卸载主题包',
                    icon: const Icon(Icons.delete_outline_rounded, size: 19),
                    onPressed: () => unawaited(controller.removeEvaPack(pack.id)),
                  ),
                ),
            ],
          ),
          SettingsSection(
            title: 'EVA 视觉与护眼细节',
            children: [
              SettingsSwitchTile(
                icon: Icons.account_circle_outlined,
                title: '空态欢迎立绘',
                subtitle: '新对话清晰展示角色立绘，发出首条消息后 300ms 自动退让',
                value: state.showPortrait,
                onChanged: (v) => unawaited(controller.setShowPortrait(v)),
              ),
              SettingsTile(
                icon: Icons.auto_awesome_outlined,
                title: '单张自定义立绘快速替换',
                subtitle: state.hasCustomPortrait
                    ? '已启用本地动漫立绘，可随时更换或恢复内置'
                    : '从相册挑选一张星绘生成图快速覆盖头像与欢迎立绘',
                value: Text(_importingPortrait ? '导入中…' : (state.hasCustomPortrait ? '已自定义' : '内置立绘')),
                onTap: _importingPortrait ? null : () => unawaited(_pickCustomPortrait()),
              ),
              if (state.hasCustomPortrait)
                SettingsTile(
                  icon: Icons.restore_outlined,
                  title: '恢复内置角色立绘',
                  subtitle: '切换回明日香 / 绫波丽 / NERV 内置成熟动漫立绘',
                  onTap: () => unawaited(_clearCustomPortrait()),
                ),
              SettingsSwitchTile(
                icon: Icons.wallpaper_outlined,
                title: '昼夜场景背景',
                subtitle: highContrast
                    ? '已检测到系统高对比度，场景背景已自动退让以保障阅读'
                    : '对话开始自动加深护眼遮罩（>= 10:1 对比度）；自定义壁纸优先让位',
                value: state.showScene,
                onChanged: (v) => unawaited(controller.setShowScene(v)),
              ),
              SettingsSwitchTile(
                icon: Icons.animation_outlined,
                title: '角色轻动效',
                subtitle: reduceMotion
                    ? '已检测到系统开启减少动画，动效已自动暂停（0 FPS）'
                    : '退后台、不可见或开启省电轻量档位时自动 0 FPS 停帧',
                value: state.enableMotion,
                onChanged: (v) => unawaited(controller.setEnableMotion(v)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

String _shortName(EvaCharacter c) => switch (c) {
  EvaCharacter.asuka => '明日香',
  EvaCharacter.rei => '绫波丽',
  EvaCharacter.nerv => 'NERV',
};
