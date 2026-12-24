import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import '../common/pressable.dart';
import 'eva_console_widgets.dart';
import 'eva_painters.dart';
import 'eva_shell_bar.dart' show EvaHomeMicroRail;
import 'eva_theme.dart';
import 'eva_visuals.dart';

export 'eva_shell_bar.dart' show EvaHomeMicroRail;

/// White Gallery State (`屏 01 · NERV // ARCHIVE`):
/// - 100% functional parity with Dark Cadillac Cockpit (`01 終端對話`, `02 作戰核心`,
///   `03 NERV 指揮部`, live `SYNC` Engine status, `AGY` Clash guard status, `記憶庫 · 風控守護 · 設置`).
/// - Top-left `NERV // ARCHIVE ⇄` 1-tap flips directly into Dark Cockpit state.
/// - 120Hz museum-grade kinetic motion: slow organic Ken-Burns hero breathing, rotating
///   sacred-geometry golden compass rings & drifting sky motes (0% face overlap!), gliding
///   metallic sheen on the vermilion plate, and live ticking Sync telemetry (0 FPS background/off-tab).
class EvaNervArchiveLightHome extends StatefulWidget {
  const EvaNervArchiveLightHome({
    super.key,
    required this.eva,
    required this.tokens,
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.runningAgy,
    required this.hivePending,
    required this.onToggleState,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
    required this.onOpenCores,
    required this.onOpenEngine,
    required this.onOpenGuard,
    required this.onOpenMemory,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int runningAgy;
  final int hivePending;
  final VoidCallback onToggleState;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;
  final VoidCallback onOpenCores;
  final VoidCallback onOpenEngine;
  final VoidCallback onOpenGuard;
  final VoidCallback onOpenMemory;

  @override
  State<EvaNervArchiveLightHome> createState() => _EvaNervArchiveLightHomeState();
}

class _EvaNervArchiveLightHomeState extends State<EvaNervArchiveLightHome>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5600),
  );
  bool _appActive = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.eva.effectiveEnableMotion) _ctrl.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant EvaNervArchiveLightHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    final run = widget.eva.effectiveEnableMotion && _appActive && _tickerEnabled;
    if (run) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else if (_ctrl.isAnimating) {
      _ctrl.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final tokens = widget.tokens;
    final (heroImg, heroAlign) = evaHeroBannerProvider(widget.eva, isDark: false, cacheWidth: 1080);

    return ColoredBox(
      color: tokens.canvasBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useScroll = constraints.maxHeight < 560;
          final body = AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final phase = _ctrl.value;
              final breathe = 1.0 + 0.030 * (0.5 - 0.5 * math.cos(phase * 2 * math.pi));
              final panX = 3.5 * math.sin(phase * 2 * math.pi);
              final syncVal = widget.connected
                  ? (98.4 + 0.72 * math.sin(phase * 2 * math.pi))
                  : (88.4 + 3.6 * math.sin(phase * 2 * math.pi));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1) Upper 50%: Living Sunlit-Ocean Hero + Volumetric Sunbeams + Glints + Dual Compass
                  Expanded(
                    flex: 50,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (widget.eva.effectiveShowScene)
                            Transform.translate(
                              offset: Offset(widget.eva.effectiveEnableMotion ? panX : 0, 0),
                              child: Transform.scale(
                                scale: widget.eva.effectiveEnableMotion ? breathe : 1.0,
                                alignment: Alignment.topCenter,
                                child: Image(
                                  image: heroImg,
                                  fit: BoxFit.cover,
                                  alignment: heroAlign,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                                ),
                              ),
                            )
                          else
                            ColoredBox(color: tokens.canvasBg),

                          // 120Hz sunlit God-rays, shimmering ocean glints, dual NERV compass & floating bokeh motes
                          if (widget.eva.effectiveEnableMotion)
                            IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(painter: EvaLightHeroKineticPainter(phase: phase)),
                              ),
                            ),

                          // Subtle airy pastel-linen top sky veil strictly across status bar & header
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
                                      tokens.canvasBg.withValues(alpha: 0.88),
                                      tokens.canvasBg.withValues(alpha: 0.44),
                                      Colors.transparent,
                                    ],
                                    stops: const [0.0, 0.56, 1.0],
                                  ),
                                ),
                              ),
                            ),
                          ),

                          // Top-Left 1-Tap Direct State Switcher (`NERV // ARCHIVE ////` + `⇄ 座舱`)
                          Positioned(
                            left: 16,
                            top: topPad + 7,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onToggleState,
                              child: Tooltip(
                                message: '一键切换至暗黑凯迪拉克座舱态',
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'NERV // ARCHIVE',
                                      style: TextStyle(
                                        fontFamily: 'EvaMatisse',
                                        fontSize: 16.2,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.4,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    EvaHazardStripe(width: 22, height: 9.5, color: tokens.accentPrimary),
                                    const SizedBox(width: 7),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.2),
                                      decoration: BoxDecoration(
                                        color: tokens.textPrimary.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: tokens.textPrimary.withValues(alpha: 0.16),
                                          width: 0.7,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.swap_horiz_rounded, size: 12, color: tokens.accentPrimary),
                                          const SizedBox(width: 2),
                                          Text(
                                            '座舱',
                                            style: TextStyle(
                                              fontSize: 10.2,
                                              fontWeight: FontWeight.w700,
                                              color: tokens.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // Top-Right Iconic Crimson NERV Emblem -> Opens Command Drawer & Background Settings
                          Positioned(
                            right: 12,
                            top: topPad,
                            child: Tooltip(
                              message: '打开指挥抽屉与背景设置',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: widget.onOpenDrawer,
                                child: SizedBox(
                                  width: 60,
                                  height: 60,
                                  child: Image.asset(
                                    'assets/eva/nerv-emblem.png',
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.medium,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) =>
                                        Icon(Icons.tune_rounded, size: 22, color: tokens.accentPrimary),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 2) Tactile Elevated Vermilion Hardware Keycap (`01 終端對話` + live wave + ENTER trigger badge)
                  Expanded(
                    flex: 25,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                      child: Pressable(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF8C1414).withValues(alpha: 0.28),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                            border: Border.all(color: const Color(0xFFFFD8B0).withValues(alpha: 0.35), width: 1.0),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Material(
                            color: tokens.accentPrimary,
                            child: InkWell(
                              onTap: widget.onOpenChats,
                              splashColor: Colors.white.withValues(alpha: 0.16),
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
                                  // Top crisp enamel rim + bottom tactile 3px press bevel
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    top: 0,
                                    height: 1.4,
                                    child: ColoredBox(color: Colors.white.withValues(alpha: 0.32)),
                                  ),
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    height: 3.5,
                                    child: ColoredBox(color: Colors.black.withValues(alpha: 0.24)),
                                  ),
                                  if (widget.eva.effectiveEnableMotion)
                                    IgnorePointer(
                                      child: CustomPaint(painter: EvaVermilionWaveSheenPainter(phase: phase)),
                                    ),
                                  // NERV L-shaped tactical corner brackets
                                  IgnorePointer(
                                    child: CustomPaint(
                                      painter: EvaKeycapCornerPainter(
                                        color: Colors.white.withValues(alpha: 0.42),
                                        length: 9,
                                        strokeWidth: 1.3,
                                      ),
                                    ),
                                  ),
                                  // Identical live Engine Sync + AGY Guard telemetry pills
                                  Positioned(
                                    right: 14,
                                    top: 12,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        GestureDetector(
                                          onTap: widget.onOpenEngine,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: 0.28),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(
                                                color: Colors.white.withValues(alpha: 0.32),
                                                width: 0.75,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  width: 6,
                                                  height: 6,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: widget.connected
                                                        ? const Color(0xFF4ADE80)
                                                        : const Color(0xFFFBBF24),
                                                  ),
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  'SYNC ${syncVal.toStringAsFixed(1)}%',
                                                  style: const TextStyle(
                                                    fontFamily: 'JetBrainsMono',
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white,
                                                    fontFeatures: [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        GestureDetector(
                                          onTap: widget.onOpenGuard,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: 0.22),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(
                                                color: Colors.white.withValues(alpha: 0.26),
                                                width: 0.75,
                                              ),
                                            ),
                                            child: Text(
                                              'AGY ${widget.runningAgy}/1 · GUARD',
                                              style: TextStyle(
                                                fontFamily: 'JetBrainsMono',
                                                fontSize: 9.2,
                                                fontWeight: FontWeight.w600,
                                                color: Colors.white.withValues(alpha: 0.92),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Crisp tactile ENTER trigger pod at bottom-right
                                  Positioned(
                                    right: 14,
                                    bottom: 14,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.45),
                                          width: 0.9,
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'ENTER',
                                            style: TextStyle(
                                              fontFamily: 'JetBrainsMono',
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 1.0,
                                              color: Colors.white,
                                            ),
                                          ),
                                          SizedBox(width: 4),
                                          Icon(Icons.arrow_forward_rounded, size: 13.5, color: Colors.white),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(18, 10, 118, 14),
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
                                                fontSize: 64,
                                                fontWeight: FontWeight.w900,
                                                height: 1.02,
                                                letterSpacing: -1.2,
                                                color: Colors.white,
                                                fontFeatures: [FontFeature.tabularFigures()],
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                const Text(
                                                  '終端對話',
                                                  style: TextStyle(
                                                    fontFamily: 'EvaMatisse',
                                                    fontSize: 32,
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
                                                    width: 24,
                                                    height: 8.5,
                                                    color: Colors.white.withValues(alpha: 0.42),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              widget.totalSingleChats > 0
                                                  ? '與指揮系統進行對話 · 共 ${widget.totalSingleChats} 條單聊'
                                                  : (widget.connected ? '與指揮系統進行對話' : '與指揮系統進行對話 · 核心待命中'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontFamily: 'EvaMatisse',
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white.withValues(alpha: 0.94),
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
                    ),
                  ),

                  // 3) Lower 20%: Dual Tactile Ceramic Hardware Keys (`02 作戰核心` | `03 NERV 指揮部`)
                  Expanded(
                    flex: 20,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _LightArchiveCell(
                              number: '02',
                              title: '作戰核心',
                              subtitle: '切換 DSH / Antigravity\n與獨立作戰空間 (${widget.coresCount} 路)',
                              accent: tokens.accentPrimary,
                              tokens: tokens,
                              onTap: widget.onOpenCores,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _LightArchiveCell(
                              number: '03',
                              title: 'NERV 指揮部',
                              subtitle: widget.hivePending > 0
                                  ? '${widget.hivePending} 項協作待拍板\n進入無界多模型蜂巢'
                                  : '多模型並行協作\n進入無界多模型蜂巢',
                              accent: const Color(0xFFD97706),
                              badge: widget.hivePending,
                              tokens: tokens,
                              onTap: widget.onOpenHive,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 4) Tactile Bottom Utility Rail
                  Padding(
                    padding: EdgeInsets.fromLTRB(12, 2, 12, bottomPad > 0 ? bottomPad + 6 : 12),
                    child: EvaHomeMicroRail(
                      tokens: tokens,
                      showHazardPrefix: true,
                      onMemory: widget.onOpenMemory,
                      onGuard: widget.onOpenGuard,
                      onSettings: widget.onOpenDrawer,
                    ),
                  ),
                ],
              );
            },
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
    required this.accent,
    required this.tokens,
    required this.onTap,
    this.badge = 0,
  });

  final String number;
  final String title;
  final String subtitle;
  final Color accent;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFFFFF), Color(0xFFF6F2E8)],
          ),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF1A1C22).withValues(alpha: 0.16), width: 1.0),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF1A1C22).withValues(alpha: 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Tactile bottom press lip
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 3,
                  child: ColoredBox(color: accent.withValues(alpha: 0.22)),
                ),
                // NERV L-shaped tactical corner brackets
                IgnorePointer(
                  child: CustomPaint(
                    painter: EvaKeycapCornerPainter(
                      color: accent.withValues(alpha: 0.42),
                      length: 7,
                      strokeWidth: 1.25,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            width: 3,
                            height: 28,
                            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            number,
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 40,
                              fontWeight: FontWeight.w900,
                              height: 1.0,
                              letterSpacing: -0.8,
                              color: tokens.textPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          if (badge > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: tokens.accentPrimary,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                badge > 9 ? '9+' : '$badge',
                                style: const TextStyle(
                                  fontFamily: 'JetBrainsMono',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          else
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: accent.withValues(alpha: 0.30), width: 0.8),
                              ),
                              child: Icon(Icons.chevron_right_rounded, size: 16, color: accent),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 19.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.2,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight: FontWeight.w500,
                          height: 1.32,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
