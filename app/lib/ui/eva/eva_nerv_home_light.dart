import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Light Mode: `NERV ARCHIVE` Archival White & Vermilion Gallery Editorial
/// paired with luminous pure-white dual-pilot artwork (`nerv-archive-light-bg.jpg`).
class EvaNervArchiveLightHome extends StatelessWidget {
  const EvaNervArchiveLightHome({
    super.key,
    required this.eva,
    required this.tokens,
    required this.themeMode,
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.hivePending,
    required this.themeTooltip,
    required this.onToggleTheme,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
    required this.onOpenCores,
    required this.onOpenGuard,
    required this.onOpenMemory,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final ThemeMode themeMode;
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int hivePending;
  final String themeTooltip;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;
  final VoidCallback onOpenCores;
  final VoidCallback onOpenGuard;
  final VoidCallback onOpenMemory;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final screenH = MediaQuery.sizeOf(context).height;
    final heroHeight = (screenH * 0.34).clamp(216.0, 310.0);

    return ColoredBox(
      color: tokens.canvasBg,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.only(bottom: 18),
        children: [
          // Top Archival Hero Container with luminous white-adapted paired artwork
          SizedBox(
            height: topPad + heroHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (eva.effectiveShowScene)
                  Image(
                    image: evaBackgroundImageProvider(eva, isDark: false, cacheWidth: 960),
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.22),
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                  )
                else
                  ColoredBox(color: tokens.canvasBg),

                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          tokens.canvasBg.withValues(alpha: 0.72),
                          Colors.transparent,
                          Colors.transparent,
                          tokens.canvasBg.withValues(alpha: 0.40),
                        ],
                        stops: const [0.0, 0.24, 0.78, 1.0],
                      ),
                    ),
                  ),
                ),

                Positioned(
                  left: 16,
                  right: 16,
                  top: topPad + 10,
                  child: Row(
                    children: [
                      Text(
                        'NERV // ARCHIVE',
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 7),
                      EvaHazardStripe(width: 26, height: 9, color: tokens.accentPrimary),
                      if (themeMode == ThemeMode.system) ...[
                        const SizedBox(width: 6),
                        Text(
                          'AUTO',
                          style: TextStyle(
                            fontSize: 9.2,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                      const Spacer(),
                      EvaHexIconButton(
                        icon: Icons.dark_mode_outlined,
                        color: tokens.textPrimary,
                        borderColor: tokens.textPrimary.withValues(alpha: 0.28),
                        fillColor: tokens.canvasBg.withValues(alpha: 0.80),
                        size: 32,
                        tooltip: themeTooltip,
                        onTap: onToggleTheme,
                      ),
                      const SizedBox(width: 6),
                      EvaHexIconButton(
                        icon: Icons.search_rounded,
                        color: tokens.textPrimary,
                        borderColor: tokens.textPrimary.withValues(alpha: 0.28),
                        fillColor: tokens.canvasBg.withValues(alpha: 0.80),
                        size: 32,
                        tooltip: '搜索单聊',
                        onTap: onOpenSearch,
                      ),
                      const SizedBox(width: 6),
                      EvaHexIconButton(
                        icon: Icons.tune_rounded,
                        color: tokens.textPrimary,
                        borderColor: tokens.textPrimary.withValues(alpha: 0.28),
                        fillColor: tokens.canvasBg.withValues(alpha: 0.80),
                        size: 32,
                        tooltip: '指挥抽屉与设置',
                        onTap: onOpenDrawer,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Full-Width Bold NERV Vermilion Hero Block: 01 终端对话
          Material(
            color: tokens.accentPrimary,
            child: InkWell(
              onTap: onOpenChats,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                '01',
                                style: TextStyle(
                                  fontSize: 38,
                                  fontWeight: FontWeight.w900,
                                  height: 0.95,
                                  letterSpacing: -1.0,
                                  color: Colors.white,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.45), width: 0.8),
                                ),
                                child: Text(
                                  connected ? 'SYNC 98.4%' : 'ENGINE STANDBY',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.0,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '终端对话',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.3,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            totalSingleChats > 0
                                ? '汇合全部作战核心单聊 · 共 $totalSingleChats 条会话'
                                : '与 DeepSeek / Antigravity / Claude / Codex / OpenCode 对话',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.8,
                              color: Colors.white.withValues(alpha: 0.86),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_rounded, size: 22, color: Colors.white),
                  ],
                ),
              ),
            ),
          ),

          // Swiss Hairline 2-Column Grid: 02 作战核心 | 03 NERV 指挥部
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _LightArchiveCell(
                    number: '02',
                    title: '作战核心',
                    subtitle: '$coresCount 路模型核心\n切换与一键登录',
                    tokens: tokens,
                    onTap: onOpenCores,
                  ),
                ),
                VerticalDivider(width: 1, thickness: 0.8, color: tokens.hairline),
                Expanded(
                  child: _LightArchiveCell(
                    number: '03',
                    title: 'NERV 指挥部',
                    subtitle: hivePending > 0 ? '$hivePending 项协作待你拍板\n点击直达蜂巢看板' : '多模型并行协作\n与单聊完全隔断',
                    badge: hivePending,
                    tokens: tokens,
                    onTap: onOpenHive,
                  ),
                ),
              ],
            ),
          ),

          Divider(height: 1, thickness: 0.8, color: tokens.hairline),

          // Editorial Bottom Micro-Rail (ZERO 工作区!)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
            child: EvaHomeMicroRail(
              tokens: tokens,
              showHazardPrefix: true,
              onMemory: onOpenMemory,
              onGuard: onOpenGuard,
              onSettings: onOpenDrawer,
            ),
          ),
        ],
      ),
    );
  }
}

class _LightArchiveCell extends StatelessWidget {
  const _LightArchiveCell({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.tokens,
    required this.onTap,
    this.badge = 0,
  });

  final String number;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    number,
                    style: TextStyle(
                      fontSize: 29,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      color: tokens.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  if (badge > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      color: tokens.accentPrimary,
                      child: Text(
                        '$badge',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: tokens.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11.4, height: 1.38, color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared clean bottom rail for both Dark and Light NERV homes (`记忆库 · 风控守护 · 设置`, ZERO `工作区`).
class EvaHomeMicroRail extends StatelessWidget {
  const EvaHomeMicroRail({
    super.key,
    required this.tokens,
    required this.onMemory,
    required this.onGuard,
    required this.onSettings,
    this.showHazardPrefix = false,
  });

  final EvaThemeTokens tokens;
  final VoidCallback onMemory;
  final VoidCallback onGuard;
  final VoidCallback onSettings;
  final bool showHazardPrefix;

  @override
  Widget build(BuildContext context) {
    Widget item(String label, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label,
          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: tokens.textSecondary),
        ),
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (showHazardPrefix) ...[
          EvaHazardStripe(width: 28, height: 9, color: tokens.accentPrimary),
          const SizedBox(width: 8),
        ],
        item('记忆库', onMemory),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w700)),
        item('风控守护', onGuard),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w700)),
        item('设置', onSettings),
      ],
    );
  }
}
