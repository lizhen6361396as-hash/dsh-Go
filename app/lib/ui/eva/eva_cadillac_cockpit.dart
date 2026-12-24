import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import '../common/pressable.dart';
import 'eva_cadillac_painters.dart';
import 'eva_console_widgets.dart';
import 'eva_nerv_home_light.dart';
import 'eva_painters.dart' show EvaKeycapCornerPainter;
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
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.runningAgy,
    required this.hivePending,
    required this.onToggleState,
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
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int runningAgy;
  final int hivePending;
  final VoidCallback onToggleState;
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
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  );
  late final AnimationController _bootCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  bool _appActive = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.eva.effectiveEnableMotion) {
      _bootCtrl.forward();
      _ctrl.repeat();
    } else {
      _bootCtrl.value = 1.0;
    }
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
    // Respect explicit user `120Hz 动态仪表` toggle + background/off-tab 0 FPS guard;
    // do NOT allow DSH Go's auto `performance.reduceMotion` probe to silently freeze the dashboard!
    final run = widget.eva.effectiveEnableMotion && _appActive && _tickerEnabled;
    if (run) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
      if (_bootCtrl.value < 1.0 && !_bootCtrl.isAnimating) _bootCtrl.forward();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop(canceled: false);
      if (_bootCtrl.isAnimating) _bootCtrl.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootCtrl.dispose();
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
                              onTap: widget.onToggleState,
                              child: Tooltip(
                                message: '一键切换至白红画廊态',
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'NERV // 02×00 · COCKPIT',
                                      style: TextStyle(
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
                                            fontSize: 33,
                                            fontWeight: FontWeight.w900,
                                            height: 1.02,
                                            letterSpacing: 0.4,
                                            color: widget.tokens.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        EvaHazardStripe(width: 24, height: 11, color: widget.tokens.accentPrimary),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(alpha: 0.08),
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(
                                              color: Colors.white.withValues(alpha: 0.18),
                                              width: 0.7,
                                            ),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.swap_horiz_rounded, size: 12, color: Color(0xFFF8B244)),
                                              SizedBox(width: 2),
                                              Text(
                                                '画廊',
                                                style: TextStyle(
                                                  fontSize: 10.2,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFFE6EAF2),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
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
                      const SizedBox(height: 8),

                      // 2) Hero Cadillac 9K OLED 270° Radial Tachometer Dial + Live Sweeping Needle
                      AnimatedBuilder(
                        animation: Listenable.merge([_ctrl, _bootCtrl]),
                        builder: (context, child) {
                          final phase = _ctrl.value;
                          final wave = math.sin(phase * 2 * math.pi - 0.5);
                          final liveSync = widget.connected ? (98.4 + 0.78 * wave) : (88.4 + 4.2 * wave);
                          final liveNeedle = widget.connected
                              ? (0.68 + 0.25 * (0.5 + 0.5 * wave))
                              : (0.54 + 0.28 * (0.5 + 0.5 * wave));
                          // Cadillac ignition sweep on open: 0 -> MAX redline -> settle into live rhythm!
                          final bt = _bootCtrl.value;
                          final normNeedle = bt < 1.0
                              ? (bt < 0.55
                                    ? Curves.easeOutCubic.transform(bt / 0.55) * 0.96
                                    : 0.96 + (liveNeedle - 0.96) * Curves.easeInOutCubic.transform((bt - 0.55) / 0.45))
                              : liveNeedle;
                          final displaySync = bt < 1.0 ? (liveSync * Curves.easeOutCubic.transform(bt)) : liveSync;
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
                                                    displaySync.toStringAsFixed(1),
                                                    style: const TextStyle(
                                                      fontFamily: 'JetBrainsMono',
                                                      fontSize: 32,
                                                      fontWeight: FontWeight.w800,
                                                      height: 1.0,
                                                      color: Color(0xFFFAFBFD),
                                                      fontFeatures: [FontFeature.tabularFigures()],
                                                    ),
                                                  ),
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
                                                    widget.connected ? '同步穩定' : '待命自檢 · 點擊啟動',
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

                      // 5) Identical 3 Core Entries matching White Screen (`01 終端對話` + `02 作戰核心` | `03 NERV 指揮部`)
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
                      Row(
                        children: [
                          Expanded(
                            child: _CockpitCompactSplitKey(
                              number: '02',
                              title: '作戰核心',
                              subtitle: 'Agent 独立空间 (${widget.coresCount} 路)',
                              bladeColor: const Color(0xFFD6E0F0),
                              numberColor: const Color(0xFFF2F4F8),
                              onTap: widget.onOpenCores,
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: _CockpitCompactSplitKey(
                              number: '03',
                              title: 'NERV 指揮部',
                              subtitle: widget.hivePending > 0 ? '${widget.hivePending} 项待拍板' : '多模型无界蜂巢',
                              bladeColor: const Color(0xFFF5A623),
                              numberColor: const Color(0xFFF5A623),
                              badge: widget.hivePending,
                              onTap: widget.onOpenHive,
                            ),
                          ),
                        ],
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
    return Pressable(
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1C2331), Color(0xFF101520)],
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: bladeColor.withValues(alpha: 0.45), width: 1.05),
          boxShadow: [
            BoxShadow(color: bladeColor.withValues(alpha: 0.16), blurRadius: 14, offset: const Offset(0, 4)),
            BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 10, offset: const Offset(0, 4)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            splashColor: bladeColor.withValues(alpha: 0.16),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 1.2,
                  child: ColoredBox(color: Colors.white.withValues(alpha: 0.16)),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: EvaKeycapCornerPainter(
                        color: bladeColor.withValues(alpha: 0.55),
                        length: 7.5,
                        strokeWidth: 1.25,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        height: 40,
                        decoration: BoxDecoration(
                          color: bladeColor,
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [BoxShadow(color: bladeColor.withValues(alpha: 0.65), blurRadius: 8)],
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
                                color: Color(0xFFF8F6F0),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.6, color: Color(0xFFA7B1C6)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: bladeColor.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: bladeColor.withValues(alpha: 0.52), width: 0.9),
                        ),
                        child: Icon(Icons.chevron_right_rounded, size: 19, color: bladeColor),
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

class _CockpitCompactSplitKey extends StatelessWidget {
  const _CockpitCompactSplitKey({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.bladeColor,
    required this.numberColor,
    required this.onTap,
    this.badge = 0,
  });

  final String number;
  final String title;
  final String subtitle;
  final Color bladeColor;
  final Color numberColor;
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
            colors: [Color(0xFF1A212E), Color(0xFF0F141E)],
          ),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: bladeColor.withValues(alpha: 0.40), width: 1.0),
          boxShadow: [
            BoxShadow(color: bladeColor.withValues(alpha: 0.12), blurRadius: 10, offset: const Offset(0, 3)),
            BoxShadow(color: Colors.black.withValues(alpha: 0.50), blurRadius: 8, offset: const Offset(0, 3)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            splashColor: bladeColor.withValues(alpha: 0.14),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 1.1,
                  child: ColoredBox(color: Colors.white.withValues(alpha: 0.14)),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: EvaKeycapCornerPainter(
                        color: bladeColor.withValues(alpha: 0.48),
                        length: 6.5,
                        strokeWidth: 1.15,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 10, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 3.5,
                            height: 18,
                            decoration: BoxDecoration(
                              color: bladeColor,
                              borderRadius: BorderRadius.circular(2),
                              boxShadow: [BoxShadow(color: bladeColor.withValues(alpha: 0.60), blurRadius: 6)],
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            number,
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              height: 1.0,
                              color: numberColor,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          if (badge > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE82E26),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                badge > 9 ? '9+' : '$badge',
                                style: const TextStyle(
                                  fontFamily: 'JetBrainsMono',
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          else
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: bladeColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: bladeColor.withValues(alpha: 0.44), width: 0.8),
                              ),
                              child: Icon(Icons.chevron_right_rounded, size: 15, color: bladeColor),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFF8F6F0),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10.8, color: Color(0xFFA7B1C6)),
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
