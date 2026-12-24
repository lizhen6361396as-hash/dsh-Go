import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../eva/eva_memory_store.dart';
import '../../feel/feel.dart';
import '../../launch/launch_import.dart';
import '../../state/eva_ui_state.dart';
import '../../state/settings_state.dart';
import '../common/brief_notice.dart';
import '../engine/engine_screen.dart';
import '../settings/antigravity_risk_guard_page.dart';
import '../settings/erhaoji_page.dart';
import '../settings/settings_screen.dart';
import 'eva_chat_bg_page.dart';
import 'eva_console_widgets.dart';
import 'eva_memory_page.dart';
import 'eva_router_page.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

Future<Directory> _evaCustomMediaDir() async {
  final base = await getApplicationSupportDirectory();
  return Directory('${base.path}/eva_custom_media').create(recursive: true);
}

/// Clean NERV Command Drawer opened from the Home/List settings button or left-edge swipe.
/// Provides system-following Light/Dark mode (`跟随系统` / `浅色` / `深色`),
/// paired Light & Dark background customization, compact wallpaper-free toggle,
/// Antigravity risk guard, memory center, T0 router, engine governance, and full settings.
class EvaCommandDrawer extends ConsumerStatefulWidget {
  const EvaCommandDrawer({super.key});

  @override
  ConsumerState<EvaCommandDrawer> createState() => _EvaCommandDrawerState();
}

class _EvaCommandDrawerState extends ConsumerState<EvaCommandDrawer> {
  bool _picking = false;

  void _push(BuildContext context, Widget page) {
    Feel.tick();
    final nav = Navigator.of(context);
    nav.pop();
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => page)));
  }

  Future<void> _pickImage({
    required String action,
    required String? previousPath,
    required Future<void> Function(String?) save,
    required String successNotice,
  }) async {
    if (_picking) return;
    setState(() => _picking = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      const limit = 20 * 1024 * 1024;
      final importer = LaunchImport(
        directory: _evaCustomMediaDir,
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
        messenger?.showBriefNotice(successNotice);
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
    final settings = ref.watch(settingsProvider);
    final settingsCtrl = ref.read(settingsProvider.notifier);
    final memCount = ref.watch(evaMemoryProvider.select((s) => s.totalCount));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Drawer(
      width: (MediaQuery.sizeOf(context).width * 0.84).clamp(292.0, 352.0),
      backgroundColor: tokens.canvasBg,
      shape: const RoundedRectangleBorder(),
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, topPad + 14, 16, bottomPad + 20),
        children: [
          // 1) Crisp NERV 02x00 Identity Header (zero cropped portrait card!)
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.accentPrimary, width: 1.4),
                ),
                child: ClipOval(
                  child: Image(
                    image: evaAvatarImageProvider(eva),
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '指揮中心',
                          style: TextStyle(
                            fontFamily: 'EvaMatisse',
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 7),
                        EvaHazardStripe(width: 24, height: 8, color: tokens.accentPrimary),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isDark ? 'NERV // COMMAND · 02×00' : 'NERV // ARCHIVE · 02×00',
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.8,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 1.5, color: tokens.accentPrimary),
          const SizedBox(height: 14),

          // 2) Dual-State Instant Switcher (White Gallery ⇄ Dark Cockpit — no system-mode middle step!)
          _SectionTitle(label: '主界面视觉状态（左上角亦可一键切换）', tokens: tokens),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('白屏画廊态')),
              ButtonSegment(value: true, label: Text('黑屏座舱态')),
            ],
            selected: {isDark},
            onSelectionChanged: (s) {
              Feel.tick();
              unawaited(settingsCtrl.setThemeMode(s.first ? ThemeMode.dark : ThemeMode.light));
            },
          ),
          const SizedBox(height: 12),

          // 3) UI Layout Mode: Full NERV Home vs Compact Wallpaper-Free Direct List
          _SectionTitle(label: '界面形态', tokens: tokens),
          const SizedBox(height: 8),
          SegmentedButton<EvaUiMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: EvaUiMode.eva, label: Text('NERV 指挥台')),
              ButtonSegment(value: EvaUiMode.standard, label: Text('简洁无图版')),
            ],
            selected: {eva.mode},
            onSelectionChanged: (s) {
              Feel.tick();
              unawaited(ctrl.setMode(s.first));
            },
          ),

          if (eva.isEva) ...[
            const SizedBox(height: 14),
            _SectionTitle(label: '内置主页背景图集（点击实时切换）', tokens: tokens),
            const SizedBox(height: 8),
            // 4 Curated Visual Thumbnail Preset Cards (2x2 clean grid)
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _BgPresetThumbCard(
                    label: '沙滩 × 仪表',
                    assetPath: evaBeachLightHeroAsset,
                    selected: eva.bgPreset == EvaBgPreset.gallery && !eva.hasCustomLightBg && !eva.hasCustomDarkBg,
                    tokens: tokens,
                    onTap: () {
                      Feel.tick();
                      unawaited(ctrl.setBgPreset(EvaBgPreset.gallery));
                    },
                  ),
                ),
                Expanded(
                  child: _BgPresetThumbCard(
                    label: '金日剪影',
                    assetPath: evaSilhouetteLightHeroAsset,
                    selected: eva.bgPreset == EvaBgPreset.silhouette && !eva.hasCustomLightBg && !eva.hasCustomDarkBg,
                    tokens: tokens,
                    onTap: () {
                      Feel.tick();
                      unawaited(ctrl.setBgPreset(EvaBgPreset.silhouette));
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _BgPresetThumbCard(
                    label: '纯白原版',
                    assetPath: evaClassicLightHeroAsset,
                    selected: eva.bgPreset == EvaBgPreset.classic && !eva.hasCustomLightBg && !eva.hasCustomDarkBg,
                    tokens: tokens,
                    onTap: () {
                      Feel.tick();
                      unawaited(ctrl.setBgPreset(EvaBgPreset.classic));
                    },
                  ),
                ),
                Expanded(
                  child: _BgPresetThumbCard(
                    label: '海滩昼夜',
                    assetPath: evaBeachDarkBgAsset,
                    selected: eva.bgPreset == EvaBgPreset.beach && !eva.hasCustomLightBg && !eva.hasCustomDarkBg,
                    tokens: tokens,
                    onTap: () {
                      Feel.tick();
                      unawaited(ctrl.setBgPreset(EvaBgPreset.beach));
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Independent White Home, Dark Dial, Chat Background & Avatar pickers
            Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.hairline, width: 0.85),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _DrawerTile(
                    icon: Icons.wallpaper_rounded,
                    title: '对话背景设置',
                    subtitle: eva.hasCustomChatBg
                        ? '已使用自定义对话背景图'
                        : (!eva.showChatBg || eva.chatBgPreset == 'none' ? '当前：纯色极净背景' : '独立设置对话壁纸与气泡透明度'),
                    tokens: tokens,
                    onTap: () => _push(context, const EvaChatBgPage()),
                  ),
                  _DrawerTile(
                    icon: Icons.light_mode_outlined,
                    title: '自由替换白屏画廊背景图',
                    subtitle: eva.hasCustomLightBg ? '已使用自定义白屏图（点右侧恢复）' : '支持从相册任意更换',
                    tokens: tokens,
                    trailing: eva.hasCustomLightBg
                        ? IconButton(
                            tooltip: '恢复默认白屏图',
                            icon: Icon(Icons.restore_rounded, size: 18, color: tokens.textSecondary),
                            onPressed: () => unawaited(ctrl.setCustomLightBgPath(null)),
                          )
                        : null,
                    onTap: () => unawaited(
                      _pickImage(
                        action: 'eva_light_bg',
                        previousPath: eva.customLightBgPath,
                        save: ctrl.setCustomLightBgPath,
                        successNotice: '已更新白屏画廊背景图',
                      ),
                    ),
                  ),
                  _DrawerTile(
                    icon: Icons.dark_mode_outlined,
                    title: '自由替换黑屏座舱仪表图',
                    subtitle: eva.hasCustomDarkBg ? '已使用自定义黑盘图（点右侧恢复）' : '支持从相册任意更换',
                    tokens: tokens,
                    trailing: eva.hasCustomDarkBg
                        ? IconButton(
                            tooltip: '恢复默认黑盘图',
                            icon: Icon(Icons.restore_rounded, size: 18, color: tokens.textSecondary),
                            onPressed: () => unawaited(ctrl.setCustomDarkBgPath(null)),
                          )
                        : null,
                    onTap: () => unawaited(
                      _pickImage(
                        action: 'eva_dark_bg',
                        previousPath: eva.customDarkBgPath,
                        save: ctrl.setCustomDarkBgPath,
                        successNotice: '已更新黑屏座舱仪表图',
                      ),
                    ),
                  ),
                  _DrawerTile(
                    icon: Icons.account_circle_outlined,
                    title: '替换主头像',
                    subtitle: eva.hasCustomPortrait ? '已使用自定义头像' : '默认：02×00 头像',
                    tokens: tokens,
                    showDivider: false,
                    trailing: eva.hasCustomPortrait
                        ? IconButton(
                            tooltip: '恢复默认头像',
                            icon: Icon(Icons.restore_rounded, size: 18, color: tokens.textSecondary),
                            onPressed: () => unawaited(ctrl.setCustomPortraitPath(null)),
                          )
                        : null,
                    onTap: () => unawaited(
                      _pickImage(
                        action: 'eva_avatar',
                        previousPath: eva.customPortraitPath,
                        save: ctrl.setCustomPortraitPath,
                        successNotice: '已更新自定义头像',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            _SliderRow(
              label: '对话字号缩放',
              valueText: '${(settings.chatTextScale * 100).round()}%',
              value: settings.chatTextScale.clamp(0.85, 1.30),
              min: 0.85,
              max: 1.30,
              accent: tokens.accentPrimary,
              textColor: tokens.textSecondary,
              onChanged: (v) => unawaited(settingsCtrl.setChatTextScale((v * 20).round() / 20.0)),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  label: const Text('专注阅读'),
                  selected: eva.focusReading,
                  onSelected: (_) => ctrl.toggleFocusReading(),
                ),
                FilterChip(
                  label: const Text('120Hz 动态效果'),
                  selected: eva.enableMotion,
                  onSelected: (v) => unawaited(ctrl.setEnableMotion(v)),
                ),
                FilterChip(
                  label: const Text('显示背景图'),
                  selected: eva.showScene,
                  onSelected: (v) => unawaited(ctrl.setShowScene(v)),
                ),
              ],
            ),
          ],

          const SizedBox(height: 14),

          // 4) Antigravity Risk Guard Highlight
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _push(context, const AntigravityRiskGuardPage()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: tokens.semanticSuccess.withValues(alpha: isDark ? 0.14 : 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.semanticSuccess.withValues(alpha: 0.34), width: 0.85),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 20, color: tokens.semanticSuccess),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Antigravity 风控红线守护',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                        ),
                        Text(
                          '指挥部硬锁 1 路 · 单聊默认 1 可调 2 · Clash 门禁',
                          style: TextStyle(fontSize: 11.2, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: tokens.textMuted),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 5) Core Functional Entries
          Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: tokens.hairline, width: 0.85),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _DrawerTile(
                  icon: Icons.admin_panel_settings_outlined,
                  title: 'Antigravity 控制中心',
                  subtitle: '应用锁 · 免审批策略 · 已归档对话 · 自检更新',
                  tokens: tokens,
                  onTap: () => _push(context, const ErhaojiPage()),
                ),
                _DrawerTile(
                  icon: Icons.psychology_alt_outlined,
                  title: '透明记忆与知识库',
                  subtitle: 'SQLite FTS5 · 当前 $memCount 条',
                  tokens: tokens,
                  onTap: () => _push(context, const EvaMemoryPage()),
                ),
                _DrawerTile(
                  icon: Icons.route_outlined,
                  title: '成本感知 T0 路由与压缩',
                  subtitle: '轻量模型分担摘要与 /compact',
                  tokens: tokens,
                  onTap: () => _push(context, const EvaRouterPage()),
                ),
                _DrawerTile(
                  icon: Icons.memory_rounded,
                  title: '本机核心引擎与电源治理',
                  subtitle: 'DSH Go 2.1.0 运行时启停与诊断',
                  tokens: tokens,
                  onTap: () => _push(context, const EngineScreen()),
                ),
                _DrawerTile(
                  icon: Icons.settings_outlined,
                  title: '全部高级设置',
                  subtitle: '模型渠道、语音、快捷键、备份与权限',
                  tokens: tokens,
                  onTap: () => _push(context, const SettingsScreen()),
                  showDivider: false,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.label, required this.tokens});

  final String label;
  final EvaThemeTokens tokens;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: TextStyle(
      fontSize: 11.2,
      fontWeight: FontWeight.w800,
      letterSpacing: 0.6,
      color: tokens.textSecondary,
    ),
  );
}

class _BgPresetThumbCard extends StatelessWidget {
  const _BgPresetThumbCard({
    required this.label,
    required this.assetPath,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final String assetPath;
  final bool selected;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? tokens.accentPrimary : tokens.hairline,
            width: selected ? 1.5 : 0.85,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 58,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image(
                    image: ResizeImage(AssetImage(assetPath), width: 240),
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.35),
                    gaplessPlayback: true,
                  ),
                  if (selected)
                    Positioned(
                      right: 5,
                      top: 5,
                      child: Container(
                        width: 17,
                        height: 17,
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
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.accent,
    required this.textColor,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final Color accent;
  final Color textColor;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: textColor)),
            const Spacer(),
            Text(valueText, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent)),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.8,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
            activeTrackColor: accent,
            thumbColor: accent,
          ),
          child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
        ),
      ],
    );
  }
}

class _DrawerTile extends StatelessWidget {
  const _DrawerTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tokens,
    required this.onTap,
    this.trailing,
    this.showDivider = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 19, color: tokens.accentPrimary),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.8,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: tokens.textMuted),
                      ),
                    ],
                  ),
                ),
                trailing ?? Icon(Icons.chevron_right_rounded, size: 17, color: tokens.textMuted),
              ],
            ),
          ),
        ),
        if (showDivider) Divider(height: 1, indent: 42, color: tokens.hairline),
      ],
    );
  }
}
