import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_memory_store.dart';
import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/settings_state.dart';
import '../common/brief_notice.dart';
import '../engine/engine_screen.dart';
import '../settings/antigravity_risk_guard_page.dart';
import '../settings/settings_screen.dart';
import '../workspace/workspaces_page.dart';
import 'eva_liquid_glass.dart';
import 'eva_memory_page.dart';
import 'eva_router_page.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Unit-03 unified left Liquid-Glass Command Drawer opened from the top-left
/// character avatar or a left-edge swipe. Keeps every visual control, risk guard,
/// memory center, and engine setting within 1–2 taps.
class EvaCommandDrawer extends ConsumerWidget {
  const EvaCommandDrawer({super.key});

  void _push(BuildContext context, Widget page) {
    Feel.tick();
    final nav = Navigator.of(context);
    nav.pop();
    unawaited(nav.push(CupertinoPageRoute<void>(builder: (_) => page)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
      width: (MediaQuery.sizeOf(context).width * 0.84).clamp(290.0, 348.0),
      backgroundColor: eva.isStandard ? (isDark ? const Color(0xFF0E1420) : const Color(0xFFF8FAFC)) : tokens.canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(28)),
      ),
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, topPad + 14, 16, bottomPad + 20),
        children: [
          // 1) Top Character Identity Card (Unit-03 style)
          if (eva.isEva)
            EvaCharacterPreviewCard(
              character: eva.character,
              selected: true,
              isDark: isDark,
              onTap: () {},
            )
          else
            EvaLiquidGlass(
              isDark: isDark,
              tint: tokens.glassFill,
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: tokens.userBubbleGradient,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('EVA Agent · 标准模式', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
                        const SizedBox(height: 2),
                        Text('纯净液态玻璃 · 零动漫干扰', style: TextStyle(fontSize: 12, color: tokens.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 14),

          // 2) Instant Mode & Theme Switchers
          EvaLiquidGlass(
            isDark: isDark,
            tint: tokens.glassFill,
            borderRadius: BorderRadius.circular(20),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<EvaUiMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: EvaUiMode.eva, label: Text('EVA 动漫')),
                          ButtonSegment(value: EvaUiMode.standard, label: Text('极简标准')),
                        ],
                        selected: {eva.mode},
                        onSelectionChanged: (s) {
                          Feel.tick();
                          unawaited(ctrl.setMode(s.first));
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    EvaCleanIconBtn(
                      icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                      color: tokens.accentPrimary,
                      tooltip: '切换深浅色',
                      onTap: () {
                        Feel.tick();
                        unawaited(
                          settingsCtrl.setThemeMode(
                            settings.themeMode == ThemeMode.dark || (settings.themeMode == ThemeMode.system && isDark)
                                ? ThemeMode.light
                                : ThemeMode.dark,
                          ),
                        );
                      },
                    ),
                  ],
                ),
                if (eva.isEva) ...[
                  const SizedBox(height: 12),
                  Row(
                    spacing: 8,
                    children: [
                      for (final c in EvaCharacter.values)
                        Expanded(
                          child: _PersonaChip(
                            character: c,
                            selected: eva.character == c && eva.activePackId == null,
                            tokens: tokens,
                            onTap: () {
                              Feel.tick();
                              unawaited(ctrl.setCharacter(c));
                            },
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _SliderRow(
                    label: '壁纸可见度',
                    valueText: '${(eva.wallpaperOpacity * 100).round()}%',
                    value: eva.wallpaperOpacity,
                    min: 0.25,
                    max: 1.0,
                    accent: tokens.accentPrimary,
                    textColor: tokens.textSecondary,
                    onChanged: (v) => unawaited(ctrl.setWallpaperOpacity(v)),
                  ),
                  _SliderRow(
                    label: '气泡通透度',
                    valueText: '${(eva.bubbleOpacity * 100).round()}%',
                    value: eva.bubbleOpacity,
                    min: 0.65,
                    max: 0.96,
                    accent: tokens.accentPrimary,
                    textColor: tokens.textSecondary,
                    onChanged: (v) => unawaited(ctrl.setBubbleOpacity(v)),
                  ),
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
                  const SizedBox(height: 4),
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
                        label: const Text('场景壁纸'),
                        selected: eva.showScene,
                        onSelected: (v) => unawaited(ctrl.setShowScene(v)),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.folder_zip_outlined, size: 16),
                        label: const Text('导入 .evapack'),
                        onPressed: () async {
                          final res = await ctrl.importEvaPack();
                          if (context.mounted) {
                            ScaffoldMessenger.maybeOf(context)?.showBriefNotice(
                              res.ok ? '已导入主题包：${res.pack!.manifest.name}' : (res.error ?? '已取消导入'),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 3) Antigravity Risk Guard Status Card
          GestureDetector(
            onTap: () => _push(context, const AntigravityRiskGuardPage()),
            child: EvaLiquidGlass(
              isDark: isDark,
              tint: tokens.semanticSuccess.withValues(alpha: isDark ? 0.14 : 0.08),
              borderRadius: BorderRadius.circular(18),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 22, color: tokens.semanticSuccess),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Antigravity 风控红线守护',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '蜂巢硬锁 1 路 · 手动单聊默认 1 可调 2 · Clash 门禁',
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

          // 4) Core Navigation Tiles
          EvaLiquidGlass(
            isDark: isDark,
            tint: tokens.glassFill,
            borderRadius: BorderRadius.circular(20),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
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
                  subtitle: '廉价模型分担摘要与 /compact',
                  tokens: tokens,
                  onTap: () => _push(context, const EvaRouterPage()),
                ),
                _DrawerTile(
                  icon: Icons.folder_open_rounded,
                  title: '工作区管理',
                  subtitle: '切换本地代码目录与项目空间',
                  tokens: tokens,
                  onTap: () => _push(context, const WorkspacesPage()),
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
                  subtitle: '模型渠道、语音、快捷键、备份与隐私',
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

class _PersonaChip extends StatelessWidget {
  const _PersonaChip({
    required this.character,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final EvaCharacter character;
  final bool selected;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatch = EvaThemeTokens.characterSwatch(character, isDark: tokens.isDark);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? swatch.withValues(alpha: tokens.isDark ? 0.26 : 0.15) : tokens.surfaceSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? swatch : tokens.hairline,
            width: selected ? 1.4 : 0.8,
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(color: swatch, shape: BoxShape.circle),
            ),
            const SizedBox(height: 4),
            Text(
              EvaThemeTokens.characterShortLabel(character),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? swatch : tokens.textPrimary,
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
            Text(valueText, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: accent)),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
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
    this.showDivider = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Icon(icon, size: 20, color: tokens.accentPrimary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
                      Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, color: tokens.textMuted)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: tokens.textMuted),
              ],
            ),
          ),
        ),
        if (showDivider) Divider(height: 1, indent: 46, color: tokens.hairline),
      ],
    );
  }
}
