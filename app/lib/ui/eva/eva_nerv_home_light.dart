import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Light Mode: `NERV // ARCHIVE` Museum-Editorial Full-Viewport Home matching
/// `_ref_phone2_zoom.jpg` pixel for pixel:
/// - NO redundant bottom tab bar (ends cleanly at `//// 记忆库 · 风控守护 · 设置`).
/// - Warm museum linen `#F1EEE5` throughout.
/// - Upper 53%: Zero-clip hero banner + tight condensed `NERV // ARCHIVE ////` + large crimson `NERV` seal.
/// - Middle 23%: Real Velon 2K archival vermilion paper plate (`nerv-vermilion-plate.jpg`) + giant
///   condensed `EvaMatisse` `01` + heavy modern condensed `终端对话`.
/// - Lower 19%: Pure Swiss hairline 2-column with floating center rule + `02 作战核心` | `03 NERV 指挥部 [2]`.
/// - Footer: `//// 记忆库 · 风控守护 · 设置` flush above Android gesture bar.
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final (heroImg, heroAlign) = evaHeroBannerProvider(eva, isDark: false, cacheWidth: 1080);

    return ColoredBox(
      color: tokens.canvasBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useScroll = constraints.maxHeight < 560;
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1) Upper 53%: Full-Bleed Uncropped Gallery Hero + Top-Right NERV Leaf Emblem
              Expanded(
                flex: 53,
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

                    // Subtle airy pastel-linen top sky veil strictly across status bar & header
                    // so `NERV // ARCHIVE` stays razor-sharp over sunlit palm leaves with 0% face touch!
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: topPad + 66,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                tokens.canvasBg.withValues(alpha: 0.86),
                                tokens.canvasBg.withValues(alpha: 0.42),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.56, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Top-Left Tight Condensed `NERV // ARCHIVE ////` + subtle dark-mode toggle
                    Positioned(
                      left: 16,
                      top: topPad + 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onTap: onToggleTheme,
                            child: Tooltip(
                              message: themeTooltip,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'NERV // ARCHIVE',
                                    style: TextStyle(
                                      fontFamily: 'EvaMatisse',
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.4,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  EvaHazardStripe(width: 26, height: 10, color: tokens.accentPrimary),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Top-Right Iconic Large Crimson NERV Fig-Leaf Seal (tap -> Command Drawer & Settings!)
                    Positioned(
                      right: 12,
                      top: topPad,
                      child: Tooltip(
                        message: '打开指挥抽屉与设置',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onOpenDrawer,
                          child: SizedBox(
                            width: 62,
                            height: 62,
                            child: Image.asset(
                              'assets/eva/nerv-emblem.png',
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => Icon(Icons.tune_rounded, size: 22, color: tokens.accentPrimary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2) Middle 23%: Real Velon 2K Archival Vermilion Poster Plate (`01 终端对话`)
              Expanded(
                flex: 23,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onOpenChats,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.asset(
                          'assets/eva/nerv-vermilion-plate.jpg',
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => ColoredBox(color: tokens.accentPrimary),
                        ),
                        // Subtle archival editorial horizontal hairline rules on right matching `_ref_phone2_zoom.jpg`
                        Positioned(
                          left: 20,
                          right: 20,
                          bottom: 22,
                          child: IgnorePointer(
                            child: Container(height: 0.7, color: Colors.white.withValues(alpha: 0.22)),
                          ),
                        ),
                        Positioned(
                          left: 20,
                          right: 20,
                          top: 88,
                          child: IgnorePointer(
                            child: Container(height: 0.6, color: Colors.white.withValues(alpha: 0.14)),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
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
                                      fontFamily: 'EvaMatisse',
                                      fontSize: 72,
                                      fontWeight: FontWeight.w900,
                                      height: 1.02,
                                      letterSpacing: -1.2,
                                      color: Colors.white,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      const Text(
                                        '終端對話',
                                        style: TextStyle(
                                          fontFamily: 'EvaMatisse',
                                          fontSize: 36,
                                          fontWeight: FontWeight.w900,
                                          height: 1.02,
                                          letterSpacing: 0.2,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 5),
                                        child: EvaHazardStripe(
                                          width: 26,
                                          height: 9,
                                          color: Colors.white.withValues(alpha: 0.34),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    totalSingleChats > 0
                                        ? '與指揮系統進行對話 · 共 $totalSingleChats 條單聊'
                                        : (connected ? '與指揮系統進行對話' : '與指揮系統進行對話 · 引擎待命中'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'EvaMatisse',
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white.withValues(alpha: 0.92),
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

              // 3) Lower 19%: Pure Typographic Swiss Hairline 2-Column with floating center divider
              Expanded(
                flex: 19,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _LightArchiveCell(
                        number: '02',
                        title: '作戰核心',
                        subtitle: '切換 DSH / Antigravity\n與獨立作戰空間 ($coresCount 路)',
                        tokens: tokens,
                        onTap: onOpenCores,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: VerticalDivider(width: 1, thickness: 0.85, color: tokens.hairline),
                    ),
                    Expanded(
                      child: _LightArchiveCell(
                        number: '03',
                        title: 'NERV 指揮部',
                        subtitle: hivePending > 0 ? '$hivePending 項協作待拍板\n進入多模型指揮部' : '多模型並行協作\n獲取更多權限與情報',
                        badge: hivePending,
                        tokens: tokens,
                        onTap: onOpenHive,
                      ),
                    ),
                  ],
                ),
              ),

              Divider(height: 1, thickness: 0.85, color: tokens.hairline),

              // 4) Flush Bottom Editorial Micro-Rail directly above Android gesture bar!
              Padding(
                padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad > 0 ? bottomPad + 6 : 12),
                child: EvaHomeMicroRail(
                  tokens: tokens,
                  showHazardPrefix: true,
                  onMemory: onOpenMemory,
                  onGuard: onOpenGuard,
                  onSettings: onOpenDrawer,
                ),
              ),
            ],
          );

          if (!useScroll) return body;
          return SingleChildScrollView(
            child: SizedBox(height: 680, child: body),
          );
        },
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
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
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
                      fontFamily: 'EvaMatisse',
                      fontSize: 52,
                      fontWeight: FontWeight.w900,
                      height: 1.02,
                      letterSpacing: -0.8,
                      color: tokens.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  if (badge > 0)
                    Container(
                      width: 21,
                      height: 21,
                      color: tokens.accentPrimary,
                      alignment: Alignment.center,
                      child: Text(
                        badge > 9 ? '9+' : '$badge',
                        style: const TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.2,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 12.6,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                  color: tokens.textSecondary,
                ),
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
    this.showRedLeftBar = false,
  });

  final EvaThemeTokens tokens;
  final VoidCallback onMemory;
  final VoidCallback onGuard;
  final VoidCallback onSettings;
  final bool showHazardPrefix;
  final bool showRedLeftBar;

  @override
  Widget build(BuildContext context) {
    Widget item(String label, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'EvaMatisse',
            fontSize: 14.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.4,
            color: tokens.textPrimary.withValues(alpha: 0.90),
          ),
        ),
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (showHazardPrefix) ...[
          EvaHazardStripe(width: 44, height: 9.5, color: tokens.accentPrimary),
          const SizedBox(width: 10),
        ] else if (showRedLeftBar) ...[
          Container(width: 2.2, height: 14, color: tokens.accentPrimary),
          const SizedBox(width: 16),
        ],
        item('記憶庫', onMemory),
        Text(
          showHazardPrefix ? '·' : '|',
          style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w700),
        ),
        item('風控守護', onGuard),
        Text(
          showHazardPrefix ? '·' : '|',
          style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w700),
        ),
        item('設置', onSettings),
      ],
    );
  }
}
