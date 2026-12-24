import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_cadillac_painters.dart';
import 'eva_console_widgets.dart';
import 'eva_nerv_home_light.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Dark Mode Home (`屏 02`): Cadillac 9K OLED Dynamic Instrument Cluster Cockpit.
/// - 120Hz hardware-accelerated Flutter `CustomPainter` (automatically drops to 0 FPS when
///   hidden via `TickerMode`, app backgrounded, or reduced motion).
/// - Curved brushed-titanium top canopy arch cleanly separating `指令終端 ////` from the dial.
/// - 270° dual-concentric radial tachometer (`00 / 25 / 50 / 75 / MAX`) with glowing molten
///   comet sweep & laser needle framing the bright canon plugsuit duo with 0% face occlusion.
/// - Digital `98.4%` readout cleanly seated in the pitch-black bottom mouth of the dial.
/// - Dual-wing telemetry pods (`AGY CONCURRENCY` & `MAGI // 指揮部`) + live 120Hz Cadillac
///   Super-Cruise 3D perspective telemetry horizon + sculpted metallic cockpit keys.
class EvaCadillacCockpit extends StatefulWidget {
  const EvaCadillacCockpit({
    super.key,
    required this.eva,
    required this.tokens,
    required this.themeMode,
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.runningAgy,
    required this.hivePending,
    required this.themeTooltip,
    required this.onToggleTheme,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenHive,
    required this.onOpenCores,
    required this.onOpenEngine,
    required this.onOpenGuard,
    required this.onOpenMemory,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final ThemeMode themeMode;
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int runningAgy;
  final int hivePending;
  final String themeTooltip;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenHive;
  final VoidCallback onOpenCores;
  final VoidCallback onOpenEngine;
  final VoidCallback onOpenGuard;
  final VoidCallback onOpenMemory;

  @override
  State<EvaCadillacCockpit> createState() => _EvaCadillacCockpitState();
}

class _EvaCadillacCockpitState extends State<EvaCadillacCockpit>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5200),
  );
  bool _appActive = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant EvaCadillacCockpit oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _syncTicker() {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = widget.eva.effectiveEnableMotion && _appActive && _tickerEnabled && !disableAnim;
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
    final (dialHeroImg, dialHeroAlign) = evaCadillacDialHeroProvider(widget.eva, cacheWidth: 720);

    return ColoredBox(
      color: const Color(0xFF05070B),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, bottomPad > 0 ? bottomPad + 6 : 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1) Cockpit Top Header + Brushed-Titanium Curved OLED Canopy Arch
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onToggleTheme,
                              child: Tooltip(
                                message: widget.themeTooltip,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.themeMode == ThemeMode.system
                                          ? 'NERV // 02×00 · COCKPIT · AUTO'
                                          : 'NERV // 02×00 · COCKPIT',
                                      style: const TextStyle(
                                        fontFamily: 'JetBrainsMono',
                                        fontSize: 10.2,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 1.0,
                                        color: Color(0xFF8A94A8),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      children: [
                                        Text(
                                          '指令終端',
                                          style: TextStyle(
                                            fontFamily: 'EvaMatisse',
                                            fontSize: 34,
                                            fontWeight: FontWeight.w900,
                                            height: 1.02,
                                            letterSpacing: 0.4,
                                            color: widget.tokens.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        EvaHazardStripe(width: 28, height: 12, color: widget.tokens.accentPrimary),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Tooltip(
                            message: '打开指挥抽屉与设置',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onOpenDrawer,
                              child: SizedBox(
                                width: 46,
                                height: 46,
                                child: Image.asset(
                                  'assets/eva/nerv-emblem.png',
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.medium,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) =>
                                      Icon(Icons.tune_rounded, size: 22, color: widget.tokens.accentPrimary),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const SizedBox(
                        height: 12,
                        child: CustomPaint(painter: EvaCadillacCanopyPainter()),
                      ),

                      // 2) Hero Cadillac 9K OLED 270° Radial Tachometer Dial + Live Sweeping Needle
                      AnimatedBuilder(
                        animation: _ctrl,
                        builder: (context, child) {
                          final phase = _ctrl.value;
                          final syncVal = widget.connected
                              ? (98.4 + 0.78 * math.sin(phase * 2 * math.pi - 0.5))
                              : 0.0;
                          final normNeedle = widget.connected
                              ? (0.72 + 0.19 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi - 0.5)))
                              : 0.22;
                          return RepaintBoundary(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.onOpenEngine,
                                  child: SizedBox(
                                    height: 268,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        if (widget.eva.effectiveShowScene)
                                          Positioned(
                                            top: 16,
                                            child: SizedBox(
                                              width: 204,
                                              height: 204,
                                              child: ShaderMask(
                                                shaderCallback: (rect) => const RadialGradient(
                                                  radius: 0.50,
                                                  colors: [Colors.white, Colors.white, Colors.transparent],
                                                  stops: [0.0, 0.70, 0.98],
                                                ).createShader(rect),
                                                blendMode: BlendMode.dstIn,
                                                child: ShaderMask(
                                                  shaderCallback: (rect) => const LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [Colors.white, Colors.white, Colors.transparent],
                                                    stops: [0.0, 0.72, 0.95],
                                                  ).createShader(rect),
                                                  blendMode: BlendMode.dstIn,
                                                  child: ClipOval(
                                                    child: Image(
                                                      image: dialHeroImg,
                                                      fit: BoxFit.cover,
                                                      alignment: dialHeroAlign,
                                                      gaplessPlayback: true,
                                                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: EvaCadillacTachometerPainter(
                                              phase: phase,
                                              normNeedle: normNeedle,
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          bottom: 8,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                                textBaseline: TextBaseline.alphabetic,
                                                children: [
                                                  Text(
                                                    widget.connected ? syncVal.toStringAsFixed(1) : 'WAIT',
                                                    style: const TextStyle(
                                                      fontFamily: 'JetBrainsMono',
                                                      fontSize: 32,
                                                      fontWeight: FontWeight.w800,
                                                      height: 1.0,
                                                      color: Color(0xFFFAFBFD),
                                                      fontFeatures: [FontFeature.tabularFigures()],
                                                    ),
                                                  ),
                                                  if (widget.connected) ...[
                                                    const SizedBox(width: 4),
                                                    const Text(
                                                      '%',
                                                      style: TextStyle(
                                                        fontFamily: 'JetBrainsMono',
                                                        fontSize: 15,
                                                        fontWeight: FontWeight.w700,
                                                        color: Color(0xFFF8A838),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 3),
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Text(
                                                    'SYNC RATE · ',
                                                    style: TextStyle(
                                                      fontFamily: 'JetBrainsMono',
                                                      fontSize: 9.5,
                                                      fontWeight: FontWeight.w600,
                                                      letterSpacing: 0.7,
                                                      color: Color(0xFF8E9AB0),
                                                    ),
                                                  ),
                                                  Text(
                                                    widget.connected ? '同步穩定' : '點擊啟動核心',
                                                    style: const TextStyle(
                                                      fontFamily: 'EvaMatisse',
                                                      fontSize: 11.2,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFFEEC070),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: EvaAgyWingPod(
                                        runningAgy: widget.runningAgy,
                                        phase: phase,
                                        onTap: widget.onOpenGuard,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: EvaMagiWingPod(
                                        pending: widget.hivePending,
                                        phase: phase,
                                        onTap: widget.onOpenHive,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                EvaCadillacHorizonPanel(
                                  phase: phase,
                                  connected: widget.connected,
                                  onTap: widget.onOpenEngine,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),

                      // 5) Sculpted Metallic Cockpit Action Keys
                      _CockpitActionKey(
                        number: '01',
                        title: '終端對話',
                        subtitle: widget.totalSingleChats > 0
                            ? '全部单聊统一入口 · 共 ${widget.totalSingleChats} 条活跃会话'
                            : '全部单聊统一入口 · 随时下达指令',
                        bladeColor: const Color(0xFFE82E26),
                        numberColor: const Color(0xFFEC342A),
                        onTap: widget.onOpenChats,
                      ),
                      const SizedBox(height: 9),
                      _CockpitActionKey(
                        number: '02',
                        title: '作戰核心 · Agent 切換',
                        subtitle: '进入 DSH / Antigravity / Claude 独立空间 (${widget.coresCount} 路)',
                        bladeColor: const Color(0xFFD6E0F0),
                        numberColor: const Color(0xFFF2F4F8),
                        onTap: widget.onOpenCores,
                      ),
                    ],
                  ),

                  // 6) Flush Bottom Utility Rail
                  Column(
                    children: [
                      const SizedBox(height: 10),
                      Divider(height: 1, thickness: 0.7, color: Colors.white.withValues(alpha: 0.14)),
                      const SizedBox(height: 6),
                      EvaHomeMicroRail(
                        tokens: widget.tokens,
                        showRedLeftBar: true,
                        onMemory: widget.onOpenMemory,
                        onGuard: widget.onOpenGuard,
                        onSettings: widget.onOpenDrawer,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CockpitActionKey extends StatelessWidget {
  const _CockpitActionKey({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.bladeColor,
    required this.numberColor,
    required this.onTap,
  });

  final String number;
  final String title;
  final String subtitle;
  final Color bladeColor;
  final Color numberColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return EvaOctagonalFrame(
      chamfer: 10,
      borderColor: const Color(0xFF4A5468),
      fillColor: const Color(0xFF0D1119),
      padding: const EdgeInsets.fromLTRB(10, 11, 14, 11),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 3.5,
            height: 40,
            decoration: BoxDecoration(
              color: bladeColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            number,
            style: TextStyle(
              fontFamily: 'EvaMatisse',
              fontSize: 34,
              fontWeight: FontWeight.w900,
              height: 1.0,
              color: numberColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 18.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFF6F4EE),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.6, color: Color(0xFF949EB2)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 22, color: bladeColor.withValues(alpha: 0.90)),
        ],
      ),
    );
  }
}
