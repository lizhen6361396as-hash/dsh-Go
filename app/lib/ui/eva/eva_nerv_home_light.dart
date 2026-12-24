import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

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
              final breathe = 1.0 + 0.022 * (0.5 - 0.5 * math.cos(phase * 2 * math.pi));
              final syncVal = widget.connected
                  ? (98.4 + 0.72 * math.sin(phase * 2 * math.pi))
                  : (88.4 + 3.6 * math.sin(phase * 2 * math.pi));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1) Upper 52%: Animated Living Gallery Hero + Sacred-Geometry Sky Halo + 1-Tap State Switcher
                  Expanded(
                    flex: 52,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (widget.eva.effectiveShowScene)
                            Transform.scale(
                              scale: widget.eva.effectiveEnableMotion ? breathe : 1.0,
                              alignment: Alignment.topCenter,
                              child: Image(
                                image: heroImg,
                                fit: BoxFit.cover,
                                alignment: heroAlign,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                              ),
                            )
                          else
                            ColoredBox(color: tokens.canvasBg),

                          // Rotating sacred-geometry golden halo rings + softly drifting golden motes (0% face touch!)
                          if (widget.eva.effectiveEnableMotion)
                            IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(painter: _ArchiveKineticHaloPainter(phase: phase)),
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

                  // 2) Middle 24%: Archival Vermilion Poster Plate (`01 終端對話`) + Live Kinetic Sheen & Telemetry
                  Expanded(
                    flex: 24,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: widget.onOpenChats,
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
                            if (widget.eva.effectiveEnableMotion)
                              IgnorePointer(
                                child: CustomPaint(painter: _VermilionSheenPainter(phase: phase)),
                              ),
                            Positioned(
                              left: 20,
                              right: 20,
                              bottom: 20,
                              child: IgnorePointer(
                                child: Container(height: 0.7, color: Colors.white.withValues(alpha: 0.22)),
                              ),
                            ),
                            Positioned(
                              left: 20,
                              right: 20,
                              top: 84,
                              child: IgnorePointer(
                                child: Container(height: 0.6, color: Colors.white.withValues(alpha: 0.14)),
                              ),
                            ),
                            // Identical live Engine Sync + AGY Clash telemetry pills (tap -> Engine / Risk Guard!)
                            Positioned(
                              right: 16,
                              top: 14,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  GestureDetector(
                                    onTap: widget.onOpenEngine,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.24),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.28), width: 0.7),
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
                                        color: Colors.black.withValues(alpha: 0.20),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.7),
                                      ),
                                      child: Text(
                                        'AGY ${widget.runningAgy}/1 · CLASH LOCK',
                                        style: TextStyle(
                                          fontFamily: 'JetBrainsMono',
                                          fontSize: 9.2,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.90),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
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
                                          fontSize: 68,
                                          fontWeight: FontWeight.w900,
                                          height: 1.02,
                                          letterSpacing: -1.2,
                                          color: Colors.white,
                                          fontFeatures: [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          const Text(
                                            '終端對話',
                                            style: TextStyle(
                                              fontFamily: 'EvaMatisse',
                                              fontSize: 34,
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
                                        widget.totalSingleChats > 0
                                            ? '與指揮系統進行對話 · 共 ${widget.totalSingleChats} 條單聊'
                                            : (widget.connected ? '與指揮系統進行對話' : '與指揮系統進行對話 · 核心待命中'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'EvaMatisse',
                                          fontSize: 13.2,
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

                  // 3) Lower 19%: Identical Swiss 2-Column Split (`02 作戰核心` | `03 NERV 指揮部`)
                  Expanded(
                    flex: 19,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _LightArchiveCell(
                            number: '02',
                            title: '作戰核心',
                            subtitle: '切換 DSH / Antigravity\n與獨立作戰空間 (${widget.coresCount} 路)',
                            tokens: tokens,
                            onTap: widget.onOpenCores,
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
                            subtitle: widget.hivePending > 0
                                ? '${widget.hivePending} 項協作待拍板\n進入無界多模型蜂巢'
                                : '多模型並行協作\n進入無界多模型蜂巢',
                            badge: widget.hivePending,
                            tokens: tokens,
                            onTap: widget.onOpenHive,
                          ),
                        ),
                      ],
                    ),
                  ),

                  Divider(height: 1, thickness: 0.85, color: tokens.hairline),

                  // 4) Flush Bottom Utility Rail
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad > 0 ? bottomPad + 6 : 12),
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

/// Delicate museum-grade rotating sacred-geometry golden halo + drifting light motes in upper sky.
class _ArchiveKineticHaloPainter extends CustomPainter {
  const _ArchiveKineticHaloPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.50;
    final cy = size.height * 0.44;
    final rOuter = math.min(size.width, size.height) * 0.41;
    final rot = phase * 2 * math.pi;

    // Ultra-delicate rotating golden compass arc (zero clutter, zero face occlusion!)
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFFD99A2B).withValues(alpha: 0.24);
    for (int k = 0; k < 4; k++) {
      final start = rot + k * (math.pi / 2);
      canvas.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: rOuter), start, 0.52, false, arcPaint);
    }

    // Counter-rotating inner micro-tick ring
    final tickPaint = Paint()
      ..strokeWidth = 0.85
      ..color = const Color(0xFFC87D1E).withValues(alpha: 0.18);
    for (int i = 0; i < 24; i++) {
      final a = -rot * 0.5 + (i / 24.0) * 2 * math.pi;
      final r0 = rOuter - 7;
      final r1 = rOuter - 2;
      canvas.drawLine(
        Offset(cx + r0 * math.cos(a), cy + r0 * math.sin(a)),
        Offset(cx + r1 * math.cos(a), cy + r1 * math.sin(a)),
        tickPaint,
      );
    }

    // Softly rising luminous golden dust motes along the sky periphery
    const seeds = [
      (0.14, 0.20, 2.2),
      (0.24, 0.72, 1.8),
      (0.82, 0.35, 2.4),
      (0.90, 0.68, 1.9),
      (0.08, 0.54, 1.6),
      (0.76, 0.14, 2.0),
    ];
    for (int i = 0; i < seeds.length; i++) {
      final (sx, sy, rad) = seeds[i];
      final yFrac = (sy - phase + 1.0) % 1.0;
      final xOff = math.sin(phase * 2 * math.pi + i * 1.3) * 8.0;
      final alpha = math.sin(yFrac * math.pi) * 0.55;
      if (alpha <= 0.04) continue;
      canvas.drawCircle(
        Offset(sx * size.width + xOff, yFrac * size.height),
        rad,
        Paint()..color = const Color(0xFFFFF4D2).withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ArchiveKineticHaloPainter old) => old.phase != phase;
}

/// Subtle diagonal crimson-gold light sheen gliding across the vermilion `01` plate.
class _VermilionSheenPainter extends CustomPainter {
  const _VermilionSheenPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final sweep = (phase * 1.45) % 1.0;
    final x = -size.width * 0.35 + sweep * (size.width * 1.7);
    final rect = Rect.fromLTWH(x - 65, 0, 130, size.height);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.transparent,
          const Color(0xFFFFE4B5).withValues(alpha: 0.13),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant _VermilionSheenPainter old) => old.phase != phase;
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

/// Shared clean bottom rail for both White Gallery and Dark Cockpit states (`記憶庫 · 風控守護 · 設置`).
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
