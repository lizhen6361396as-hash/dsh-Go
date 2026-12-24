import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Light Mode: `NERV ARCHIVE` Museum-Editorial Full-Viewport Home matching the
/// approved middle phone of `eva-true-nerv-design-system.jpg` millimeter for millimeter:
/// - Upper ~50%: Full uncropped canon-plugsuit gold-sun artwork with pure `#F6F5F0` top margin
///   so Asuka & Rei's heads and eyes stay 100% below the status bar and Dynamic Island.
/// - Middle ~22.5%: Bold full-width NERV vermilion `01 终端对话` hero block with giant editorial
///   Serif numerals and subtle diagonal watermark stripes.
/// - Lower ~21.5%: Pure typographic Swiss hairline 2-column `02 作战核心 | 03 NERV 指挥部`.
/// - Footer 44dp: Flush `//// 记忆库 · 风控守护 · 设置` rail with ZERO dead bottom whitespace.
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
    final (heroImg, heroAlign) = evaHeroBannerProvider(eva, isDark: false, cacheWidth: 1080);

    return ColoredBox(
      color: tokens.canvasBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final minH = constraints.maxHeight;
          // Guarantee 100% full-viewport fill with zero dead bottom void on normal phones,
          // while still scrolling gracefully on tiny landscape or ultra-large text scales.
          final useScroll = minH < 560;
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1) Upper ~50%: Full-Bleed Uncropped Gallery Hero (heads 100% clear of status bar!)
              Expanded(
                flex: 50,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (eva.effectiveShowScene)
                      Image(
                        image: heroImg,
                        fit: BoxFit.cover,
                        alignment: heroAlign,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                      )
                    else
                      ColoredBox(color: tokens.canvasBg),

                    // Subtle top edge blend into archival #F6F5F0 so status bar stays razor-clean
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: topPad + 44,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                tokens.canvasBg.withValues(alpha: 0.92),
                                tokens.canvasBg.withValues(alpha: 0.45),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.58, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Minimalist Top Editorial Strip (clean borderless icons, never overlaps faces!)
                    Positioned(
                      left: 16,
                      right: 12,
                      top: topPad + 6,
                      child: Row(
                        children: [
                          Text(
                            'NERV // ARCHIVE',
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.1,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          EvaHazardStripe(width: 24, height: 8.5, color: tokens.accentPrimary),
                          const Spacer(),
                          _SubtleHeaderIcon(
                            icon: Icons.dark_mode_outlined,
                            color: tokens.textPrimary.withValues(alpha: 0.78),
                            tooltip: themeTooltip,
                            onTap: onToggleTheme,
                          ),
                          _SubtleHeaderIcon(
                            icon: Icons.search_rounded,
                            color: tokens.textPrimary.withValues(alpha: 0.78),
                            tooltip: '搜索单聊',
                            onTap: onOpenSearch,
                          ),
                          _SubtleHeaderIcon(
                            icon: Icons.tune_rounded,
                            color: tokens.textPrimary.withValues(alpha: 0.78),
                            tooltip: '指挥抽屉与设置',
                            onTap: onOpenDrawer,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // 2) Middle ~22.5%: Bold Architectural NERV Vermilion Hero Block (`01 终端对话`)
              Expanded(
                flex: 23,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onOpenChats,
                    child: Ink(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFD1211B), Color(0xFFB81813)],
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Subtle architectural diagonal watermark stripes on right edge
                          Positioned(
                            right: -8,
                            top: 0,
                            bottom: 0,
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: 0.11,
                                child: EvaHazardStripe(
                                  width: 84,
                                  height: 180,
                                  color: Colors.white,
                                  stripeWidth: 10,
                                  gap: 9,
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      '01',
                                      style: TextStyle(
                                        fontFamily: 'serif',
                                        fontSize: 56,
                                        fontWeight: FontWeight.w700,
                                        height: 0.88,
                                        letterSpacing: -1.5,
                                        color: Colors.white,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text(
                                          '终端对话',
                                          style: TextStyle(
                                            fontSize: 25,
                                            fontWeight: FontWeight.w900,
                                            height: 1.08,
                                            letterSpacing: 0.5,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        EvaHazardStripe(
                                          width: 24,
                                          height: 9,
                                          color: Colors.white.withValues(alpha: 0.42),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      totalSingleChats > 0
                                          ? '与指挥系统进行对话 · 共 $totalSingleChats 条单聊'
                                          : (connected ? '与指挥系统及全部作战核心进行对话' : '点击进入终端对话 · 引擎待命中'),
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
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 3) Lower ~21.5%: Pure Typographic Swiss Hairline 2-Column (`02 作战核心 | 03 NERV 指挥部`)
              Expanded(
                flex: 21,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _LightArchiveCell(
                        number: '02',
                        title: '作战核心',
                        subtitle: '$coresCount 路模型核心\n查看作战状态与方案',
                        tokens: tokens,
                        onTap: onOpenCores,
                      ),
                    ),
                    VerticalDivider(width: 1, thickness: 0.85, color: tokens.hairline),
                    Expanded(
                      child: _LightArchiveCell(
                        number: '03',
                        title: 'NERV 指挥部',
                        subtitle: hivePending > 0 ? '$hivePending 项协作待拍板\n进入多模型指挥部' : '多模型并行协作\n与单聊完全隔断',
                        badge: hivePending,
                        tokens: tokens,
                        onTap: onOpenHive,
                      ),
                    ),
                  ],
                ),
              ),

              Divider(height: 1, thickness: 0.85, color: tokens.hairline),

              // 4) Flush Bottom Editorial Micro-Rail (ZERO dead whitespace!)
              SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: EvaHomeMicroRail(
                    tokens: tokens,
                    showHazardPrefix: true,
                    onMemory: onOpenMemory,
                    onGuard: onOpenGuard,
                    onSettings: onOpenDrawer,
                  ),
                ),
              ),
            ],
          );

          if (!useScroll) return body;
          return SingleChildScrollView(
            child: SizedBox(height: 640, child: body),
          );
        },
      ),
    );
  }
}

class _SubtleHeaderIcon extends StatelessWidget {
  const _SubtleHeaderIcon({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 18,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Center(child: Icon(icon, size: 19, color: color)),
        ),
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
          padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    number,
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 42,
                      fontWeight: FontWeight.w700,
                      height: 0.90,
                      letterSpacing: -1.0,
                      color: tokens.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  if (badge > 0)
                    Container(
                      width: 20,
                      height: 20,
                      color: tokens.accentPrimary,
                      alignment: Alignment.center,
                      child: Text(
                        badge > 9 ? '9+' : '$badge',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: tokens.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.4, height: 1.40, color: tokens.textSecondary),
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
          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: tokens.textPrimary.withValues(alpha: 0.82)),
        ),
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (showHazardPrefix) ...[
          EvaHazardStripe(width: 32, height: 8.5, color: tokens.accentPrimary),
          const SizedBox(width: 10),
        ],
        item('记忆库', onMemory),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w800)),
        item('风控守护', onGuard),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w800)),
        item('设置', onSettings),
      ],
    );
  }
}
