import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../feel/feel.dart';
import '../../launch/launch_import.dart';
import '../../state/eva_ui_state.dart';
import '../common/brief_notice.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

Future<Directory> _evaChatBgMediaDir() async {
  final base = await getApplicationSupportDirectory();
  return Directory('${base.path}/eva_custom_media').create(recursive: true);
}

/// Dedicated Chat Background Customization page (`對話背景`) accessible from both
/// Command Drawer and System Settings.
class EvaChatBgPage extends ConsumerStatefulWidget {
  const EvaChatBgPage({super.key});

  @override
  ConsumerState<EvaChatBgPage> createState() => _EvaChatBgPageState();
}

class _EvaChatBgPageState extends ConsumerState<EvaChatBgPage> {
  bool _picking = false;

  Future<void> _pickChatBg() async {
    if (_picking) return;
    setState(() => _picking = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final prev = ref.read(evaUiProvider).customChatBgPath;
    try {
      const limit = 20 * 1024 * 1024;
      final importer = LaunchImport(
        directory: _evaChatBgMediaDir,
        maxBytes: limit,
        pictureLimit: limit,
        videos: false,
        action: 'eva_chat_bg',
      );
      final (picked, problem) = await importer.pick();
      if (!mounted) return;
      if (picked != null) {
        // Copy to a fresh timestamped path & clear image cache so replacements always show immediately.
        final dir = await _evaChatBgMediaDir();
        final ext = picked.path.contains('.') ? picked.path.split('.').last : 'jpg';
        final fresh = File('${dir.path}/eva_chat_bg_${DateTime.now().millisecondsSinceEpoch}.$ext');
        await File(picked.path).copy(fresh.path);
        if (picked.path != fresh.path) {
          try {
            await File(picked.path).delete();
          } catch (_) {}
        }
        await ref.read(evaUiProvider.notifier).setCustomChatBgPath(fresh.path);
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        if (prev != null && prev != fresh.path) {
          try {
            final old = File(prev);
            if (old.existsSync()) await old.delete();
          } catch (_) {}
        }
        messenger?.showBriefNotice('已更新对话室专属背景图');
      } else if (problem != null && problem != LaunchImportProblem.cancelled) {
        messenger?.showBriefNotice('图片导入失败，请更换 JPG/PNG/WebP 图片重试');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final ctrl = ref.read(evaUiProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final previewImg = evaChatBackgroundImageProvider(eva, isDark: isDark, cacheWidth: 640);
    final userWp = eva.chatBgOpacity.clamp(0.15, 1.0);
    final wpOpacity = (userWp * 0.90).clamp(0.18, 1.0);
    final veil = ((1.0 - userWp) * 0.62 + (isDark ? 0.22 : 0.18)).clamp(0.12, 0.84);
    final blur = eva.chatBgBlur.clamp(0.0, 24.0);
    final brightness = eva.chatBgBrightness.clamp(0.30, 1.40);
    final bubbleFill = (isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5))
        .withValues(alpha: eva.bubbleOpacity.clamp(0.65, 0.98));

    Widget? previewArt;
    if (previewImg != null) {
      Widget img = Image(
        image: previewImg,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.22),
        gaplessPlayback: true,
      );
      if ((brightness - 1.0).abs() > 0.01) {
        img = ColorFiltered(colorFilter: evaBrightnessFilter(brightness), child: img);
      }
      if (blur > 0.1) {
        img = ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp),
          child: img,
        );
      }
      previewArt = Opacity(opacity: wpOpacity, child: img);
    }

    const presets = <(String?, String, String?)>[
      (null, '跟随主页', null),
      ('none', '纯色极净', null),
      ('beach_light', '阳光沙滩', evaBeachLightBgAsset),
      ('beach_dark', '月夜海滩', evaBeachDarkBgAsset),
      ('archive_light', '暖白原版', evaClassicLightHeroAsset),
      ('command_dark', '暗金战斗服', evaGalleryDarkBgAsset),
      ('silhouette', '金日剪影', evaSilhouetteLightHeroAsset),
    ];

    return AppPage.list(
      title: '對話背景',
      subtitle: const Text('独立设置对话室壁纸、可见度与回复卡片不透明度，不影响主页画布'),
      children: [
        // 1) Live Real-Time Chat Backdrop Preview Card
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Container(
            height: 184,
            decoration: BoxDecoration(
              color: tokens.canvasBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: tokens.hairline, width: 0.9),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (previewArt != null) previewArt,
                if (previewArt != null) Container(color: tokens.canvasBg.withValues(alpha: veil)),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: tokens.accentPrimary,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(12),
                              topRight: Radius.circular(4),
                              bottomLeft: Radius.circular(12),
                              bottomRight: Radius.circular(12),
                            ),
                          ),
                          child: const Text(
                            '帮我检查这次接口变更与风控状态',
                            style: TextStyle(fontSize: 12.2, color: Colors.white),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: bubbleFill,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: tokens.hairline, width: 0.85),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '已核验全部 6 项红线规则，链路与签名均正常。',
                              style: TextStyle(fontSize: 12.2, height: 1.4, color: tokens.textPrimary),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '亮度 ${(brightness * 100).round()}% · 模糊 ${blur.toStringAsFixed(0)}px · 清晰度 ${(userWp * 100).round()}%',
                              style: TextStyle(fontSize: 10.5, color: tokens.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // 2) Master Toggle & Custom Photo Picker
        SettingsSection(
          title: '背景开关与自定义图片',
          children: [
            SettingsSwitchTile(
              icon: Icons.wallpaper_rounded,
              title: '显示对话室背景图',
              subtitle: '关闭后对话页保持纯色极净背景，长文阅读零干扰',
              value: eva.showChatBg,
              onChanged: (v) => unawaited(ctrl.setShowChatBg(v)),
            ),
            SettingsTile(
              icon: Icons.photo_library_outlined,
              title: '从相册自由替换对话背景图',
              subtitle: eva.hasCustomChatBg ? '已应用自定义对话背景（点击重新选择）' : '支持任意本地 JPG / PNG / WebP 图片',
              trailing: eva.hasCustomChatBg
                  ? IconButton(
                      tooltip: '恢复预设',
                      icon: Icon(Icons.restore_rounded, size: 19, color: tokens.textSecondary),
                      onPressed: () => unawaited(ctrl.setCustomChatBgPath(null)),
                    )
                  : null,
              onTap: _picking ? null : () => unawaited(_pickChatBg()),
            ),
          ],
        ),

        // 3) Built-in Curated Chat Background Presets
        SettingsSection(
          title: '内置对话背景预设',
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: presets.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.92,
                ),
                itemBuilder: (context, index) {
                  final (key, label, asset) = presets[index];
                  final selected = !eva.hasCustomChatBg &&
                      ((key == null && eva.chatBgPreset == null && eva.showChatBg) ||
                          (key == 'none' && (!eva.showChatBg || eva.chatBgPreset == 'none')) ||
                          (key != null && key != 'none' && eva.chatBgPreset == key && eva.showChatBg));
                  return GestureDetector(
                    onTap: () {
                      Feel.tick();
                      unawaited(ctrl.setChatBgPreset(key));
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: tokens.canvasBg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: selected ? tokens.accentPrimary : tokens.hairline,
                          width: selected ? 1.6 : 0.85,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (asset != null)
                                  Image(
                                    image: ResizeImage(AssetImage(asset), width: 220),
                                    fit: BoxFit.cover,
                                    alignment: const Alignment(0, -0.35),
                                    gaplessPlayback: true,
                                  )
                                else
                                  Center(
                                    child: Icon(
                                      key == 'none' ? Icons.format_color_reset_rounded : Icons.auto_awesome_rounded,
                                      size: 22,
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                if (selected)
                                  Positioned(
                                    right: 5,
                                    top: 5,
                                    child: Container(
                                      width: 18,
                                      height: 18,
                                      decoration: BoxDecoration(
                                        color: tokens.accentPrimary,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.check_rounded, size: 12, color: Colors.white),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11.2,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                color: selected ? tokens.accentPrimary : tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),

        // 4) Fine-grained Brightness, Blur & Opacity Tuning
        SettingsSection(
          title: '亮度、模糊度与阅读对比度',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text('对话背景亮度', style: TextStyle(fontSize: 13.5, color: tokens.textPrimary)),
                      const Spacer(),
                      Text(
                        '${(brightness * 100).round()}%',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tokens.accentPrimary),
                      ),
                    ],
                  ),
                  Slider(
                    value: brightness,
                    min: 0.30,
                    max: 1.40,
                    activeColor: tokens.accentPrimary,
                    onChanged: eva.showChatBg ? (v) => unawaited(ctrl.setChatBgBrightness(v)) : null,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('对话背景模糊度', style: TextStyle(fontSize: 13.5, color: tokens.textPrimary)),
                      const Spacer(),
                      Text(
                        blur < 0.2 ? '无模糊' : '${blur.toStringAsFixed(1)} px',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tokens.accentPrimary),
                      ),
                    ],
                  ),
                  Slider(
                    value: blur,
                    min: 0.0,
                    max: 24.0,
                    activeColor: tokens.accentPrimary,
                    onChanged: eva.showChatBg ? (v) => unawaited(ctrl.setChatBgBlur(v)) : null,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('对话背景可见度', style: TextStyle(fontSize: 13.5, color: tokens.textPrimary)),
                      const Spacer(),
                      Text(
                        '${(eva.chatBgOpacity * 100).round()}%',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tokens.accentPrimary),
                      ),
                    ],
                  ),
                  Slider(
                    value: eva.chatBgOpacity.clamp(0.15, 1.0),
                    min: 0.15,
                    max: 1.0,
                    activeColor: tokens.accentPrimary,
                    onChanged: eva.showChatBg ? (v) => unawaited(ctrl.setChatBgOpacity(v)) : null,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('AI 回复卡片不透明度', style: TextStyle(fontSize: 13.5, color: tokens.textPrimary)),
                      const Spacer(),
                      Text(
                        '${(eva.bubbleOpacity * 100).round()}%',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tokens.accentPrimary),
                      ),
                    ],
                  ),
                  Slider(
                    value: eva.bubbleOpacity.clamp(0.65, 0.96),
                    min: 0.65,
                    max: 0.96,
                    activeColor: tokens.accentPrimary,
                    onChanged: (v) => unawaited(ctrl.setBubbleOpacity(v)),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        Feel.tick();
                        unawaited(ctrl.resetChatBgAdjustments());
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 17),
                      label: const Text('恢复默认亮度与模糊'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
