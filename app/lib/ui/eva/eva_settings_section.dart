import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../launch/launch_import.dart';
import '../../state/eva_ui_state.dart';
import '../common/brief_notice.dart';
import '../settings/settings_widgets.dart';

Future<Directory> _evaCustomMediaDirectory() async {
  final base = await getApplicationSupportDirectory();
  return Directory('${base.path}/eva_custom_media').create(recursive: true);
}

/// Appearance → EVA Agent section.
/// Provides NERV Console / Compact Wallpaper-Free mode switch, paired Light/Dark
/// background preset & independent custom image pickers, custom avatar, and Focus Reading.
class EvaAppearanceSection extends ConsumerStatefulWidget {
  const EvaAppearanceSection({super.key});

  @override
  ConsumerState<EvaAppearanceSection> createState() => _EvaAppearanceSectionState();
}

class _EvaAppearanceSectionState extends ConsumerState<EvaAppearanceSection> {
  bool _importing = false;
  bool _importingPack = false;

  Future<void> _importEvaPack() async {
    if (_importingPack) return;
    setState(() => _importingPack = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final result = await ref.read(evaUiProvider.notifier).importEvaPack();
      if (!mounted || result.cancelled) return;
      if (result.ok && result.pack != null) {
        messenger?.showBriefNotice('已装载主题包：${result.pack!.name}（${result.pack!.assetSummary}）');
      } else if (result.error != null) {
        messenger?.showBriefNotice(result.error!);
      }
    } finally {
      if (mounted) setState(() => _importingPack = false);
    }
  }

  Future<void> _pickCustomImage({
    required String action,
    required String? previousPath,
    required Future<void> Function(String?) save,
    required String successText,
  }) async {
    if (_importing) return;
    setState(() => _importing = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      const limit = 20 * 1024 * 1024;
      final importer = LaunchImport(
        directory: _evaCustomMediaDirectory,
        maxBytes: limit,
        pictureLimit: limit,
        videos: false,
        action: action,
      );
      final (picked, problem) = await importer.pick();
      if (!mounted) return;
      if (picked != null) {
        await save(picked.path);
        if (previousPath != null && previousPath != picked.path) {
          try {
            final old = File(previousPath);
            if (old.existsSync()) await old.delete();
          } catch (_) {}
        }
        messenger?.showBriefNotice(successText);
      } else if (problem != null && problem != LaunchImportProblem.cancelled) {
        final msg = switch (problem) {
          LaunchImportProblem.tooLarge || LaunchImportProblem.overLimit => '图片超过 20 MB 上限，请换一张轻一点的图片',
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

  Future<void> _clearPath(String? oldPath, Future<void> Function(String?) save, String notice) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await save(null);
    if (oldPath != null && oldPath.isNotEmpty) {
      try {
        final f = File(oldPath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
    if (mounted) messenger?.showBriefNotice(notice);
  }

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final state = ref.watch(evaUiProvider);
    final controller = ref.read(evaUiProvider.notifier);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final activePack = state.activePack;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsSection(
          title: 'EVA NERV 视觉模式',
          children: [
            SettingsSegmentTile<EvaUiMode>(
              title: '界面形态',
              subtitle: state.isEva
                  ? 'NERV 双模态：随系统自动切换浅色 ARCHIVE 白红画廊与深色 COMMAND 控制台'
                  : '简洁无图版：去掉背景图片，直达精简小字号统一单聊列表',
              segments: const [
                PillSegment(EvaUiMode.eva, 'NERV 指挥台'),
                PillSegment(EvaUiMode.standard, '简洁无图版'),
              ],
              selected: state.mode,
              onChanged: (mode) => unawaited(controller.setMode(mode)),
            ),
            if (state.isEva)
              SettingsSegmentTile<EvaBgPreset>(
                title: '内置昼夜双版背景',
                subtitle: '自动跟随浅色/深色主题无缝切换对应背景图',
                segments: const [
                  PillSegment(EvaBgPreset.gallery, '原版战斗服'),
                  PillSegment(EvaBgPreset.silhouette, '金日剪影'),
                  PillSegment(EvaBgPreset.beach, '海滩昼夜'),
                ],
                selected: state.bgPreset,
                onChanged: (preset) => unawaited(controller.setBgPreset(preset)),
              ),
            if (state.isEva)
              SettingsSwitchTile(
                icon: Icons.chrome_reader_mode_outlined,
                title: '专注阅读模式',
                subtitle: '一键临时归零背景图片与动效，进入纯净护眼读代码/长文模式',
                value: state.focusReading,
                onChanged: controller.setFocusReading,
              ),
          ],
        ),
        if (state.isEva) ...[
          SettingsSection(
            title: '自定义昼夜背景与头像',
            children: [
              SettingsTile(
                icon: Icons.light_mode_outlined,
                title: '自定义浅色背景图',
                subtitle: state.hasCustomLightBg ? '已启用自定义浅色背景' : '浅色模式下自动显示的背景图',
                value: Text(_importing ? '导入中…' : (state.hasCustomLightBg ? '已自定义' : '内置默认')),
                onTap: _importing
                    ? null
                    : () => unawaited(
                          _pickCustomImage(
                            action: 'eva_light_bg',
                            previousPath: state.customLightBgPath,
                            save: controller.setCustomLightBgPath,
                            successText: '已导入自定义浅色背景图',
                          ),
                        ),
              ),
              if (state.hasCustomLightBg)
                SettingsTile(
                  icon: Icons.restore_outlined,
                  title: '恢复内置浅色背景图',
                  onTap: () => unawaited(
                    _clearPath(state.customLightBgPath, controller.setCustomLightBgPath, '已恢复内置浅色背景图'),
                  ),
                ),
              SettingsTile(
                icon: Icons.dark_mode_outlined,
                title: '自定义深色背景图',
                subtitle: state.hasCustomDarkBg ? '已启用自定义深色背景' : '深色模式下自动显示的背景图',
                value: Text(_importing ? '导入中…' : (state.hasCustomDarkBg ? '已自定义' : '内置默认')),
                onTap: _importing
                    ? null
                    : () => unawaited(
                          _pickCustomImage(
                            action: 'eva_dark_bg',
                            previousPath: state.customDarkBgPath,
                            save: controller.setCustomDarkBgPath,
                            successText: '已导入自定义深色背景图',
                          ),
                        ),
              ),
              if (state.hasCustomDarkBg)
                SettingsTile(
                  icon: Icons.restore_outlined,
                  title: '恢复内置深色背景图',
                  onTap: () => unawaited(
                    _clearPath(state.customDarkBgPath, controller.setCustomDarkBgPath, '已恢复内置深色背景图'),
                  ),
                ),
              SettingsTile(
                icon: Icons.account_circle_outlined,
                title: '自定义主头像',
                subtitle: state.hasCustomPortrait ? '已启用本地头像，可随时更换或恢复' : '从相册选择一张图片覆盖主头像',
                value: Text(_importing ? '导入中…' : (state.hasCustomPortrait ? '已自定义' : '内置默认')),
                onTap: _importing
                    ? null
                    : () => unawaited(
                          _pickCustomImage(
                            action: 'eva_portrait',
                            previousPath: state.customPortraitPath,
                            save: controller.setCustomPortraitPath,
                            successText: '已导入自定义头像',
                          ),
                        ),
              ),
              if (state.hasCustomPortrait)
                SettingsTile(
                  icon: Icons.restore_outlined,
                  title: '恢复内置头像',
                  onTap: () => unawaited(
                    _clearPath(state.customPortraitPath, controller.setCustomPortraitPath, '已恢复内置头像'),
                  ),
                ),
              SettingsSwitchTile(
                icon: Icons.wallpaper_outlined,
                title: '昼夜场景背景',
                subtitle: highContrast
                    ? '已检测到系统高对比度，场景背景已自动退让以保障阅读'
                    : '对话开始自动加深护眼遮罩（>= 10:1 对比度）',
                value: state.showScene,
                onChanged: (v) => unawaited(controller.setShowScene(v)),
              ),
              SettingsSwitchTile(
                icon: Icons.animation_outlined,
                title: '轻动效',
                subtitle: reduceMotion
                    ? '已检测到系统开启减少动画，动效已自动暂停（0 FPS）'
                    : '退后台、不可见或开启省电轻量档位时自动 0 FPS 停帧',
                value: state.enableMotion,
                onChanged: (v) => unawaited(controller.setEnableMotion(v)),
              ),
            ],
          ),
          SettingsSection(
            title: '本地主题包（.evapack）',
            children: [
              SettingsTile(
                icon: Icons.inventory_2_outlined,
                title: '导入本地 .evapack 主题包',
                subtitle: '支持昼夜场景与自定义色板（单包 <= 8 MB）',
                value: Text(_importingPack ? '解包中…' : '选择文件'),
                onTap: _importingPack ? null : () => unawaited(_importEvaPack()),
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
        ],
      ],
    );
  }
}
