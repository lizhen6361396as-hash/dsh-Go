import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/notify_state.dart';
import '../engine/engine_status.dart' show humanizeRuntimeError;
import '../onboarding/onboarding_flow.dart' show OnboardingStep;
import '../onboarding/runtime_setup_page.dart' show showRuntimeLogSheet;
import '../onboarding/setup_progress.dart' show installEtaProvider, runtimeInstallProvider;
import '../theme/theme.dart' show dshSystemOverlay;
import 'eva_character_card.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart' show evaAvatarImageProvider;

/// Streamlined 2-step EVA Agent first-install onboarding flow.
/// Completely replaces DSH Go's legacy welcome / anti-piracy / slim / appearance / key wizard:
/// Step 1: Welcome + live 3-theme preview + 1-tap local engine initialization (or remote host).
/// Step 2: Sleek EVA synchronization progress ring while the bundled runtime unpacks, then
///         enters EvaAppShell automatically.
class EvaOnboardingFlow extends ConsumerStatefulWidget {
  const EvaOnboardingFlow({
    super.key,
    required this.step,
    required this.onStartLocal,
    required this.onRemote,
    required this.onRuntimeReady,
  });

  final OnboardingStep step;
  final VoidCallback onStartLocal;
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
    _finishTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) widget.onRuntimeReady();
    });
  }

  String _stepText(RuntimeProgressEvent? progress, RuntimePhase phase) {
    if (phase == RuntimePhase.installed || phase == RuntimePhase.starting || phase == RuntimePhase.running) {
      return '本地核心与多模型蜂巢桥同步完成，正在进入指挥台…';
    }
    final step = (progress?.step ?? '').toLowerCase();
    if (step.contains('extract') || step.contains('unpack') || step.contains('tar')) {
      return '正在解压本机核心运行环境（首次约需 1～2 分钟）…';
    }
    if (step.contains('verify') || step.contains('check')) {
      return '正在校验本机运行时完整性…';
    }
    if (step.contains('bridge') || step.contains('agent') || step.contains('config')) {
      return '正在装配多模型蜂巢桥与风控护栏…';
    }
    return '正在部署 EVA Agent 本机运行环境，请保持页面在前台…';
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final isWelcome = widget.step == OnboardingStep.welcome;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(isDark ? Brightness.dark : Brightness.light),
      child: Scaffold(
        backgroundColor: tokens.canvasBg,
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [tokens.sceneTop, tokens.sceneMid, tokens.sceneBottom],
            ),
          ),
          child: SafeArea(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: isWelcome
                  ? _buildWelcome(context, eva, tokens)
                  : _buildInstall(context, eva, tokens),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWelcome(BuildContext context, EvaUiState eva, EvaThemeTokens tokens) {
    return ListView(
      key: const ValueKey('eva-onboarding-welcome'),
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 28),
      children: [
        Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: tokens.accentPrimary.withValues(alpha: 0.60), width: 1.8),
              boxShadow: [
                BoxShadow(
                  color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.24 : 0.14),
                  blurRadius: 24,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            padding: const EdgeInsets.all(4),
            child: ClipOval(
              child: Image(
                image: evaAvatarImageProvider(eva),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                gaplessPlayback: true,
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(
            'EVA Agent',
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              color: tokens.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            '独立个人多模型智能体 · 蜂巢协作 · 记忆与手机技能',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
        ),
        const SizedBox(height: 24),

        // 3 concise core capabilities
        EvaLiquidGlass(
          isDark: tokens.isDark,
          tint: tokens.glassFill,
          borderRadius: BorderRadius.circular(20),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            children: [
              _HighlightRow(
                icon: Icons.hexagon_outlined,
                title: '多模型对话与 NERV 蜂巢协作',
                subtitle: '直连 Antigravity、DeepSeek、Claude、Codex、OpenCode 并行评审',
                tokens: tokens,
              ),
              Divider(height: 20, color: tokens.hairline),
              _HighlightRow(
                icon: Icons.psychology_outlined,
                title: '本地透明记忆与成本路由',
                subtitle: 'SQLite FTS5 知识库检索、T0 轻量路由、Diff 与检查点回退',
                tokens: tokens,
              ),
              Divider(height: 20, color: tokens.hairline),
              _HighlightRow(
                icon: Icons.shield_outlined,
                title: '账号风控护栏与自由换装',
                subtitle: '蜂巢 AGY 1 路硬锁、Clash 节点门禁，随时手动更换头像壁纸',
                tokens: tokens,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        Text(
          '选择初始视觉主题（进入后可随时更换或导入自定义图）',
          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: tokens.textSecondary),
        ),
        const SizedBox(height: 10),
        Row(
          spacing: 8,
          children: [
            for (final c in EvaCharacter.values)
              Expanded(
                child: EvaCharacterPreviewCard(
                  character: c,
                  selected: eva.character == c,
                  isDark: tokens.isDark,
                  onTap: () {
                    Feel.tick();
                    unawaited(ref.read(evaUiProvider.notifier).setCharacter(c));
                  },
                ),
              ),
          ],
        ),
        const SizedBox(height: 26),

        SizedBox(
          height: 50,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.accentPrimary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
            ),
            onPressed: () {
              Feel.tick();
              widget.onStartLocal();
            },
            child: const Text('初始化本机核心并进入'),
          ),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: () {
            Feel.tick();
            widget.onRemote();
          },
          child: Text(
            '暂不安装本机运行环境，先连接远程主机',
            style: TextStyle(fontSize: 12.8, color: tokens.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildInstall(BuildContext context, EvaUiState eva, EvaThemeTokens tokens) {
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
    final failed = !done && (status.phase == RuntimePhase.error || (status.phase == RuntimePhase.notInstalled && launchFailed));

    if (done) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleComplete());
    }

    final pct = done ? 1.0 : (state.progress?.fraction ?? 0.0);
    final pctInt = (pct * 100).round().clamp(0, 100);
    final errText = failed ? humanizeRuntimeError(status.error ?? '本机运行环境初始化失败，请重试。') : null;

    return Padding(
      key: const ValueKey('eva-onboarding-install'),
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
      child: Column(
        children: [
          const Spacer(flex: 2),
          SizedBox(
            width: 176,
            height: 176,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size.square(176),
                  painter: _EvaInstallRingPainter(
                    fraction: pct,
                    accent: failed ? tokens.semanticDanger : (done ? tokens.semanticSuccess : tokens.accentPrimary),
                    track: tokens.hairline,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (done)
                      Icon(Icons.check_rounded, size: 42, color: tokens.semanticSuccess)
                    else if (failed)
                      Icon(Icons.error_outline_rounded, size: 40, color: tokens.semanticDanger)
                    else
                      Text(
                        '$pctInt%',
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: tokens.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      done ? 'SYNC COMPLETE' : (failed ? 'SYNC HALTED' : 'CORE SYNC'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Text(
            done ? 'EVA Agent 已就绪' : (failed ? '本机核心初始化中断' : '正在部署 EVA Agent 本机核心'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: tokens.textPrimary),
          ),
          const SizedBox(height: 10),
          Text(
            errText ?? _stepText(state.progress, status.phase),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.2, height: 1.5, color: failed ? tokens.semanticDanger : tokens.textSecondary),
          ),
          const Spacer(flex: 3),
          if (failed) ...[
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accentPrimary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
          ] else ...[
            TextButton(
              onPressed: () => unawaited(showRuntimeLogSheet(context, title: '实时部署日志')),
              child: Text('查看实时部署日志', style: TextStyle(fontSize: 12.5, color: tokens.textMuted)),
            ),
          ],
        ],
      ),
    );
  }
}

class _HighlightRow extends StatelessWidget {
  const _HighlightRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tokens,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: tokens.accentPrimary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 12, height: 1.38, color: tokens.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}

class _EvaInstallRingPainter extends CustomPainter {
  const _EvaInstallRingPainter({required this.fraction, required this.accent, required this.track});

  final double fraction;
  final Color accent;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = track,
    );
    final sweep = (fraction <= 0 ? 0.06 : fraction.clamp(0.0, 1.0)) * math.pi * 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..color = accent,
    );
  }

  @override
  bool shouldRepaint(covariant _EvaInstallRingPainter old) =>
      old.fraction != fraction || old.accent != accent || old.track != track;
}
