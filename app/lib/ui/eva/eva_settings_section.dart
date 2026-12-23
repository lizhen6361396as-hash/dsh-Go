import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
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

/// Appearance → EVA Agent section. Only compiled into the EVA Agent variant's
/// UI path (the build constant keeps it hidden in every other variant).
class EvaAppearanceSection extends ConsumerStatefulWidget {
  const EvaAppearanceSection({super.key});

  @override
  ConsumerState<EvaAppearanceSection> createState() => _EvaAppearanceSectionState();
}

class _EvaAppearanceSectionState extends ConsumerState<EvaAppearanceSection> {
  bool _importing = false;

  Future<void> _pickCustomPortrait() async {
    if (_importing) return;
    setState(() => _importing = true);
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
        messenger?.showBriefNotice('已导入自定义立绘');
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
      if (mounted) setState(() => _importing = false);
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsSection(
          title: 'EVA 双模式',
          children: [
            SettingsSegmentTile<EvaUiMode>(
              title: '界面模式',
              subtitle: state.isEva ? 'EVA 视觉 · ${_shortName(state.character)}' : '标准界面：彻底隐藏 EVA 装饰层',
              segments: const [
                PillSegment(EvaUiMode.eva, 'EVA 视觉'),
                PillSegment(EvaUiMode.standard, '标准'),
              ],
              selected: state.mode,
              onChanged: (mode) => unawaited(controller.setMode(mode)),
            ),
          ],
        ),
        if (state.isEva) ...[
          SettingsSection(
            title: 'EVA 角色',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Stack cleanly on narrow screens or large accessibility text scales.
                    final stackCards = constraints.maxWidth < 300 || textScale >= 1.25;
                    if (stackCards) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, c) in EvaCharacter.values.indexed) ...[
                            if (i > 0) const SizedBox(height: 8),
                            EvaCharacterPreviewCard(
                              character: c,
                              selected: state.character == c,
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
                              selected: state.character == c,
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
            title: 'EVA 视觉元素',
            children: [
              SettingsSwitchTile(
                icon: Icons.account_circle_outlined,
                title: '角色立绘',
                subtitle: '空对话显示角色立绘，对话开始后自动退让',
                value: state.showPortrait,
                onChanged: (v) => unawaited(controller.setShowPortrait(v)),
              ),
              SettingsTile(
                icon: Icons.auto_awesome_outlined,
                title: '星绘 / 自定义立绘',
                subtitle: state.hasCustomPortrait
                    ? '已启用本地动漫立绘，可随时更换或恢复内置'
                    : '从相册导入星绘等生成的角色立绘（覆盖空对话与状态头像）',
                value: Text(_importing ? '导入中…' : (state.hasCustomPortrait ? '已自定义' : '内置立绘')),
                onTap: _importing ? null : () => unawaited(_pickCustomPortrait()),
              ),
              if (state.hasCustomPortrait)
                SettingsTile(
                  icon: Icons.restore_outlined,
                  title: '恢复内置角色立绘',
                  subtitle: '切换回明日香 / 绫波丽 / NERV 内置动漫头像',
                  onTap: () => unawaited(_clearCustomPortrait()),
                ),
              SettingsSwitchTile(
                icon: Icons.wallpaper_outlined,
                title: '场景背景',
                subtitle: highContrast
                    ? '已检测到系统高对比度，场景背景已自动退让以保障阅读'
                    : '对话开始后自动加深护眼遮罩；开启自定义壁纸时自动让位',
                value: state.showScene,
                onChanged: (v) => unawaited(controller.setShowScene(v)),
              ),
              SettingsSwitchTile(
                icon: Icons.animation_outlined,
                title: '角色动效',
                subtitle: reduceMotion
                    ? '已检测到系统开启减少动画，动效已自动暂停（0 FPS）'
                    : '空对话立绘轻浮动；退后台或不可见时自动停帧',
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
