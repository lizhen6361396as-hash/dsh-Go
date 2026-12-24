import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/notify_state.dart';
import '../engine/engine_status.dart' show humanizeRuntimeError;
import '../onboarding/access_step.dart' show AccessStepPage;
import '../onboarding/onboarding_flow.dart' show OnboardingStep;
import '../onboarding/runtime_setup_page.dart' show showRuntimeLogSheet;
import '../onboarding/setup_progress.dart' show installEtaProvider, runtimeInstallProvider;
import '../theme/theme.dart' show dshSystemOverlay;
import 'eva_console_widgets.dart';
import 'eva_telemetry_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart' show evaHeroBannerProvider;

/// Streamlined NERV EVA Agent first-install onboarding flow:
/// - Zero DSH Go whale splash, anti-piracy channels notice, slim wizard, or forced API key wall.
/// - Preserves full Android first-install permissions walkthrough (`AccessStepPage`) while
///   unpacking the local runtime in the background!
/// - Every screen uses `SizedBox.expand` so zero right-side white strip ever occurs.
class EvaOnboardingFlow extends ConsumerStatefulWidget {
  const EvaOnboardingFlow({
    super.key,
    required this.step,
    required this.onStartLocal,
    required this.onAccessDone,
    required this.onRemote,
    required this.onRuntimeReady,
  });

  final OnboardingStep step;
  final VoidCallback onStartLocal;
  final VoidCallback onAccessDone;
  final VoidCallback onRemote;
  final VoidCallback onRuntimeReady;

  @override
  ConsumerState<EvaOnboardingFlow> createState() => _EvaOnboardingFlowState();
}

class _EvaOnboardingFlowState extends ConsumerState<EvaOnboardingFlow> {
  bool _installTriggered = false;
  bool _finishScheduled = false;
  bool _notifyPrimed = false;
  Timer? _finishTimer;

  @override
  void initState() {
    super.initState();
    if (widget.step != OnboardingStep.welcome) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureUnpackStarted());
    }
  }

  @override
  void didUpdateWidget(covariant EvaOnboardingFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.step == OnboardingStep.welcome && widget.step != OnboardingStep.welcome) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureUnpackStarted());
    }
  }

  @override
  void dispose() {
    _finishTimer?.cancel();
    super.dispose();
  }

  void _ensureUnpackStarted({bool force = false, bool dropKept = false}) {
    if (!mounted) return;
    if (!force && _installTriggered) return;
    final phase = ref.read(localRuntimeProvider).status.phase;
    if (phase == RuntimePhase.notInstalled || force) {
      _installTriggered = true;
      ref.read(installEtaProvider);
      unawaited(ref.read(runtimeInstallProvider.notifier).install(dropKept: dropKept));
    }
  }

  void _scheduleComplete() {
    if (_finishScheduled) return;
    _finishScheduled = true;
    _finishTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) widget.onRuntimeReady();
    });
  }

  String _stepText(RuntimeProgressEvent? progress, RuntimePhase phase) {
    if (phase == RuntimePhase.installed || phase == RuntimePhase.starting || phase == RuntimePhase.running) {
      return '本机核心与多模型指挥部同步完成，正在进入指令终端…';
    }
    final step = (progress?.step ?? '').toLowerCase();
    if (step.contains('extract') || step.contains('unpack') || step.contains('tar')) {
      return '正在解压本机核心运行环境（首次约需 1～2 分钟）…';
    }
    if (step.contains('verify') || step.contains('check')) {
      return '正在校验本机运行时完整性…';
    }
    if (step.contains('bridge') || step.contains('agent') || step.contains('config')) {
      return '正在装配作战核心桥与风控红线护栏…';
    }
    return '正在部署 EVA Agent 本机运行环境，请保持页面在前台…';
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(isDark ? Brightness.dark : Brightness.light),
      child: Scaffold(
        backgroundColor: tokens.canvasBg,
        body: SizedBox.expand(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            child: switch (widget.step) {
              OnboardingStep.welcome => _buildWelcome(context, eva, tokens),
              OnboardingStep.access => _buildAccessWithProgress(context, tokens),
              _ => _buildInstall(context, tokens),
            },
          ),
        ),
      ),
    );
  }

  Widget _buildWelcome(BuildContext context, EvaUiState eva, EvaThemeTokens tokens) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final screenH = MediaQuery.sizeOf(context).height;
    final heroH = (screenH * 0.44).clamp(280.0, 410.0);
    final (heroImg, heroAlign) = evaHeroBannerProvider(eva, isDark: tokens.isDark, cacheWidth: 1080);

    return SizedBox.expand(
      key: const ValueKey('eva-onboarding-welcome'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top paired Light/Dark gallery artwork hero — zero clipped heads!
          SizedBox(
            height: heroH,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: heroImg,
                  fit: BoxFit.cover,
                  alignment: heroAlign,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topPad + 44,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          tokens.canvasBg.withValues(alpha: 0.92),
                          tokens.canvasBg.withValues(alpha: 0.40),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
                  Positioned(
                    right: 14,
                    top: topPad + 2,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Image.asset(
                        'assets/eva/nerv-emblem.png',
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    top: topPad + 8,
                    child: Row(
                      children: [
                        Text(
                          tokens.isDark ? 'NERV // COMMAND' : 'NERV // ARCHIVE',
                          style: TextStyle(
                            fontFamily: 'EvaMatisse',
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        EvaHazardStripe(width: 26, height: 9, color: tokens.accentPrimary),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, bottomPad + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'EVA AGENT',
                    style: TextStyle(
                      fontFamily: 'EvaMatisse',
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.0,
                      height: 1.04,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '独立个人多作战核心智能体 · NERV 指挥部 · 本地记忆与手机技能',
                    style: TextStyle(fontSize: 12.2, height: 1.4, color: tokens.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  Container(height: 1.5, color: tokens.accentPrimary),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          _FeatureLine(
                            code: '01',
                            title: '统一终端对话',
                            desc: 'DeepSeek / Antigravity / Claude / Codex / OpenCode 单聊汇合一处，按图标直观区分',
                            tokens: tokens,
                          ),
                          const SizedBox(height: 10),
                          _FeatureLine(
                            code: '02',
                            title: 'NERV 指挥部强隔断',
                            desc: '多模型并行评审、编码审查与拍板决策独立分区，绝不污染单聊列表',
                            tokens: tokens,
                          ),
                          const SizedBox(height: 10),
                          _FeatureLine(
                            code: '03',
                            title: '风控护栏与系统昼夜自适应',
                            desc: 'Clash 门禁与并发保护；随系统自动切换白红画廊与暗曜石控制台',
                            tokens: tokens,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.accentPrimary,
                        foregroundColor: Colors.white,
                        shape: const RoundedRectangleBorder(),
                        textStyle: const TextStyle(
                          fontFamily: 'EvaMatisse',
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      onPressed: () {
                        Feel.tick();
                        widget.onStartLocal();
                      },
                      child: const Text('部署本机核心并配置权限'),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () {
                      Feel.tick();
                      widget.onRemote();
                    },
                    child: Text(
                      '暂不安装本机运行环境，改连远程主机',
                      style: TextStyle(fontSize: 12.2, color: tokens.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// First-install Android permissions walkthrough (`AccessStepPage`) running smoothly
  /// while the bundled local runtime unpacks in the background!
  Widget _buildAccessWithProgress(BuildContext context, EvaThemeTokens tokens) {
    final state = ref.watch(localRuntimeProvider);
    final status = state.status;
    final done = status.phase == RuntimePhase.installed ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.running;
    final pct = done ? 1.0 : (state.progress?.fraction ?? 0.05);
    final pctInt = (pct * 100).round().clamp(0, 100);
    final topPad = MediaQuery.paddingOf(context).top;

    return SizedBox.expand(
      key: const ValueKey('eva-onboarding-access'),
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(16, topPad + 8, 16, 10),
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(bottom: BorderSide(color: tokens.accentPrimary, width: 1.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      done ? 'CORE READY 100%' : '后台同步本机核心 $pctInt%',
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: done ? tokens.semanticSuccess : tokens.accentPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '权限配置 · 可按需跳过',
                      style: TextStyle(fontSize: 11, color: tokens.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                EvaSlantedEnergyBar(fraction: pct, segments: 12, height: 10),
              ],
            ),
          ),
          Expanded(
            child: AccessStepPage(onDone: widget.onAccessDone),
          ),
        ],
      ),
    );
  }

  Widget _buildInstall(BuildContext context, EvaThemeTokens tokens) {
    ref.listen(localRuntimeProvider.select((s) => s.progress), (_, next) {
      if (next != null && !_notifyPrimed) {
        _notifyPrimed = true;
        unawaited(ref.read(notifyChannelProvider).status().then<void>((_) {}, onError: (_) {}));
      }
    });
    final state = ref.watch(localRuntimeProvider);
    final launchFailed = ref.watch(runtimeInstallProvider);
    final status = state.status;
    final installedCurrent = status.installedVersion != null && status.installedVersion == status.bundledVersion;
    final done = status.phase == RuntimePhase.installed ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.running ||
        status.phase == RuntimePhase.stopping ||
        (status.phase == RuntimePhase.error && installedCurrent);
    final failed =
        !done && (status.phase == RuntimePhase.error || (status.phase == RuntimePhase.notInstalled && launchFailed));

    if (done) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleComplete());
    }

    final pct = done ? 1.0 : (state.progress?.fraction ?? 0.04);
    final pctInt = (pct * 100).round().clamp(0, 100);
    final errText = failed ? humanizeRuntimeError(status.error ?? '本机运行环境初始化失败，请重试。') : null;

    return SafeArea(
      key: const ValueKey('eva-onboarding-install'),
      child: SizedBox.expand(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    'NERV // CORE DEPLOY',
                    style: TextStyle(
                      fontFamily: 'EvaMatisse',
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: tokens.accentPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  EvaHazardStripe(width: 28, height: 9, color: tokens.accentPrimary),
                ],
              ),
              const Spacer(flex: 2),
              EvaOctagonalFrame(
                borderColor: failed
                    ? tokens.semanticDanger
                    : (done ? tokens.semanticSuccess : tokens.accentSecondary),
                fillColor: tokens.surface,
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          done ? '100%' : '$pctInt%',
                          style: TextStyle(
                            fontFamily: 'EvaMatisse',
                            fontSize: 48,
                            fontWeight: FontWeight.w900,
                            height: 0.96,
                            color: failed ? tokens.semanticDanger : tokens.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Text(
                            done ? 'SYNC COMPLETE' : (failed ? 'SYNC HALTED' : 'SYNCHRONIZING'),
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                              color: failed
                                  ? tokens.semanticDanger
                                  : (done ? tokens.semanticSuccess : tokens.accentSecondary),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    EvaSlantedEnergyBar(fraction: pct, segments: 12, height: 22),
                    const SizedBox(height: 16),
                    EvaProcessStepStrip(
                      activeStep: done ? 3 : (pct >= 0.75 ? 2 : (pct >= 0.35 ? 1 : 0)),
                      tokens: tokens,
                      labels: const ['解压', '校验', '装配', '就绪'],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      done ? 'EVA Agent 已就绪' : (failed ? '本机核心部署中断' : '正在部署 EVA Agent 本机核心'),
                      style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900, color: tokens.textPrimary),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      errText ?? _stepText(state.progress, status.phase),
                      style: TextStyle(
                        fontSize: 12.6,
                        height: 1.48,
                        color: failed ? tokens.semanticDanger : tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(flex: 3),
              if (failed) ...[
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.accentPrimary,
                      foregroundColor: Colors.white,
                      shape: const RoundedRectangleBorder(),
                    ),
                    onPressed: () => _ensureUnpackStarted(force: true),
                    child: const Text('重新部署本机核心'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => unawaited(showRuntimeLogSheet(context, title: '部署日志')),
                      child: Text('查看部署日志', style: TextStyle(color: tokens.textSecondary)),
                    ),
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: widget.onRemote,
                      child: Text('改连远程主机', style: TextStyle(color: tokens.textSecondary)),
                    ),
                  ],
                ),
              ] else
                Center(
                  child: TextButton(
                    onPressed: () => unawaited(showRuntimeLogSheet(context, title: '实时部署日志')),
                    child: Text('查看实时部署日志', style: TextStyle(fontSize: 12.4, color: tokens.textMuted)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureLine extends StatelessWidget {
  const _FeatureLine({
    required this.code,
    required this.title,
    required this.desc,
    required this.tokens,
  });

  final String code;
  final String title;
  final String desc;
  final EvaThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          code,
          style: TextStyle(
            fontFamily: 'EvaMatisse',
            fontSize: 24,
            fontWeight: FontWeight.w900,
            height: 0.96,
            color: tokens.accentPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 15.8,
                  fontWeight: FontWeight.w900,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 1.5),
              Text(desc, style: TextStyle(fontSize: 11.8, height: 1.4, color: tokens.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}
