import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_theme.dart';

const _asukaAvatarAsset = 'assets/eva/asuka-avatar.jpg';
const _reiAvatarAsset = 'assets/eva/rei-avatar.jpg';
const _nervAvatarAsset = 'assets/eva/nerv-avatar.jpg';
const _reiWallpaperLightAsset = 'assets/rei-wallpaper-light.jpg';
const _reiWallpaperDarkAsset = 'assets/rei-wallpaper-dark.jpg';

String _avatarAssetFor(EvaCharacter character) => switch (character) {
  EvaCharacter.asuka => _asukaAvatarAsset,
  EvaCharacter.rei => _reiAvatarAsset,
  EvaCharacter.nerv => _nervAvatarAsset,
};

/// Lightweight mood indicator for active agent runs in EVA mode.
enum EvaRunMood { thinking, tool, waitingApproval, error }

/// Full-bleed EVA scene behind the chat. Standard mode never mounts this
/// widget; system high-contrast mode and the scene switch both yield cleanly.
class EvaSceneBackdrop extends StatelessWidget {
  const EvaSceneBackdrop({super.key, required this.state, required this.isDark, this.dimmed = false});

  final EvaUiState state;
  final bool isDark;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    if (!evaUiBuild || !state.effectiveShowScene || highContrast) return const SizedBox.shrink();
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark);
    // Guarantee comfortable reading contrast when messages are on screen.
    final veil = dimmed ? (isDark ? 0.62 : 0.56) : (isDark ? 0.26 : 0.20);

    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [tokens.sceneTop, tokens.sceneMid, tokens.sceneBottom],
                  ),
                ),
              ),
              if (tokens.character == EvaCharacter.rei)
                Opacity(
                  opacity: dimmed ? (isDark ? 0.24 : 0.16) : (isDark ? 0.42 : 0.30),
                  child: Image.asset(
                    isDark ? _reiWallpaperDarkAsset : _reiWallpaperLightAsset,
                    fit: BoxFit.cover,
                    cacheWidth: 720,
                    filterQuality: FilterQuality.low,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                  ),
                ),
              CustomPaint(
                painter: _EvaSceneAtmospherePainter(
                  character: tokens.character,
                  isDark: isDark,
                  primary: tokens.accentPrimary,
                  secondary: tokens.accentSecondary,
                ),
              ),
              ColoredBox(color: tokens.canvasBg.withValues(alpha: veil)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Empty-chat hero card. Lives only inside the empty state, so it steps aside
/// as soon as a conversation has messages.
/// Respects Reduced Motion, TickerMode visibility, and app background lifecycle
/// so idle/hidden screens draw at 0 FPS.
class EvaWelcomeHero extends StatefulWidget {
  const EvaWelcomeHero({super.key, required this.state, this.agentTag});

  final EvaUiState state;

  /// Optional external agent label (e.g. Antigravity / Claude Code / Codex).
  final String? agentTag;

  @override
  State<EvaWelcomeHero> createState() => _EvaWelcomeHeroState();
}

class _EvaWelcomeHeroState extends State<EvaWelcomeHero> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _float;
  bool _appActive = true;
  bool _tickerEnabled = true;
  bool _reduceMotion = false;

  bool get _shouldFloat =>
      evaUiBuild &&
      widget.state.effectiveEnableMotion &&
      widget.state.effectiveShowPortrait &&
      _appActive &&
      _tickerEnabled &&
      !_reduceMotion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive == active) return;
    _appActive = active;
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant EvaWelcomeHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  void _syncMotion() {
    if (_shouldFloat) {
      _float ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 3400));
      if (!_float!.isAnimating) _float!.repeat(reverse: true);
    } else if (_float != null && _float!.isAnimating) {
      _float!.stop(canceled: false);
      _float!.value = 0;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _float?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild || !widget.state.effectiveShowPortrait) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(widget.state.character, isDark: isDark);
    final size = MediaQuery.sizeOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    // Automatically switch to compact horizontal layout on short/keyboard/narrow+large-font viewports.
    final compact = keyboardOpen || size.height < 640 || (size.width < 370 && textScale >= 1.2);
    final badgeText = widget.agentTag != null && widget.agentTag!.trim().isNotEmpty
        ? '${tokens.codeBadge} · ${widget.agentTag!.trim()}'
        : tokens.codeBadge;

    Widget card = Container(
      constraints: BoxConstraints(maxWidth: compact ? 292 : 264),
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
          : const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(compact ? 18 : 22),
        border: Border.all(color: tokens.rimStart, width: 0.9),
        boxShadow: [
          BoxShadow(
            color: tokens.sceneGlow.withValues(alpha: isDark ? 0.14 : 0.09),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: compact
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PortraitAvatar(
                  size: 48,
                  character: tokens.character,
                  isDark: isDark,
                  tokens: tokens,
                  customPath: widget.state.customPortraitPath,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EvaModeBadge(tokens: tokens, labelOverride: badgeText),
                      const SizedBox(height: 4),
                      Text(
                        EvaThemeTokens.characterLabel(tokens.character),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: tokens.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PortraitAvatar(
                  size: 86,
                  character: tokens.character,
                  isDark: isDark,
                  tokens: tokens,
                  customPath: widget.state.customPortraitPath,
                ),
                const SizedBox(height: 10),
                EvaModeBadge(tokens: tokens, labelOverride: badgeText),
                const SizedBox(height: 6),
                Text(
                  EvaThemeTokens.characterLabel(tokens.character),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
    );

    if (_float != null && _shouldFloat) {
      card = AnimatedBuilder(
        animation: _float!,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, math.sin(_float!.value * math.pi) * -3.5),
          child: child,
        ),
        child: card,
      );
    }

    return Semantics(
      container: true,
      label: '${tokens.displayTitle}，${tokens.emptyGreeting}',
      child: ExcludeSemantics(
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: card),
      ),
    );
  }
}

/// Subtle runtime EVA companion badge displayed next to active controls while a
/// turn is running or awaiting confirmation. Renders nothing in Standard mode.
class EvaRunStatusChip extends StatelessWidget {
  const EvaRunStatusChip({super.key, required this.state, required this.mood});

  final EvaUiState state;
  final EvaRunMood mood;

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild || !state.isEva) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark);
    final (accent, phrase) = switch (mood) {
      EvaRunMood.thinking => (tokens.accentPrimary, _thinkingPhrase(state.character)),
      EvaRunMood.tool => (tokens.accentSecondary, _toolPhrase(state.character)),
      EvaRunMood.waitingApproval => (tokens.semanticWarning, '等待指挥官确认'),
      EvaRunMood.error => (tokens.semanticDanger, '同步异常 · 待处理'),
    };
    return Semantics(
      container: true,
      label: '${tokens.displayTitle}：$phrase',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 3, 9, 3),
          decoration: BoxDecoration(
            color: tokens.glassFill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: isDark ? 0.45 : 0.34), width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: _CharacterImage(
                    character: tokens.character,
                    isDark: isDark,
                    tokens: tokens,
                    fit: BoxFit.cover,
                    customPath: state.customPortraitPath,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${tokens.codeBadge} · $phrase',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _thinkingPhrase(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '贰号机高速推演中',
    EvaCharacter.rei => '同步分析中',
    EvaCharacter.nerv => 'MAGI 联合演算中',
  };

  static String _toolPhrase(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '执行指令中',
    EvaCharacter.rei => '工具链路运行中',
    EvaCharacter.nerv => '战术模块执行中',
  };
}

class EvaModeBadge extends StatelessWidget {
  const EvaModeBadge({super.key, required this.tokens, this.labelOverride});

  final EvaThemeTokens tokens;
  final String? labelOverride;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.18 : 0.11),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.48 : 0.34), width: 0.75),
    ),
    child: Text(
      labelOverride ?? tokens.codeBadge,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: tokens.accentPrimary,
        letterSpacing: 0.6,
      ),
    ),
  );
}

/// Character preview used by the appearance settings. Uses bundled anime art
/// for Asuka, Rei and NERV and degrades gracefully to a painted emblem if an
/// asset fails to decode.
class EvaCharacterPreviewCard extends StatelessWidget {
  const EvaCharacterPreviewCard({
    super.key,
    required this.character,
    required this.selected,
    required this.isDark,
    required this.onTap,
    this.compactHorizontal = false,
  });

  final EvaCharacter character;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;
  final bool compactHorizontal;

  @override
  Widget build(BuildContext context) {
    final tokens = EvaThemeTokens.resolve(character, isDark: isDark);
    final label = EvaThemeTokens.characterLabel(character);
    final shortLabel = EvaThemeTokens.characterShortLabel(character);

    final previewThumb = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.sceneTop, tokens.sceneBottom],
              ),
            ),
          ),
          _CharacterImage(character: character, isDark: isDark, tokens: tokens, fit: BoxFit.cover),
          Positioned(
            left: 4,
            right: 4,
            bottom: 4,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.52),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  tokens.codeBadge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final content = compactHorizontal
        ? Row(
            children: [
              SizedBox(width: 64, height: 48, child: previewThumb),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? tokens.accentPrimary : tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tokens.emptySubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.2, color: tokens.textSecondary),
                    ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check_circle_rounded, size: 18, color: tokens.accentPrimary),
              ],
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 60, width: double.infinity, child: previewThumb),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded, size: 13, color: tokens.accentPrimary),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Text(
                      shortLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? tokens.accentPrimary : tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );

    return Semantics(
      button: true,
      selected: selected,
      label: 'EVA 角色，$label',
      hint: selected ? '当前已选中' : '点击切换为此角色主题',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Ink(
              padding: compactHorizontal ? const EdgeInsets.all(10) : const EdgeInsets.fromLTRB(8, 8, 8, 9),
              decoration: BoxDecoration(
                color: selected
                    ? tokens.accentPrimary.withValues(alpha: isDark ? 0.20 : 0.10)
                    : tokens.surfaceSoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? tokens.accentPrimary : tokens.hairline,
                  width: selected ? 1.6 : 0.8,
                ),
              ),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

class _PortraitAvatar extends StatelessWidget {
  const _PortraitAvatar({
    required this.size,
    required this.character,
    required this.isDark,
    required this.tokens,
    this.customPath,
  });

  final double size;
  final EvaCharacter character;
  final bool isDark;
  final EvaThemeTokens tokens;
  final String? customPath;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tokens.accentPrimary.withValues(alpha: 0.85), tokens.accentSecondary.withValues(alpha: 0.72)],
      ),
    ),
    child: ClipOval(
      child: _CharacterImage(
        character: character,
        isDark: isDark,
        tokens: tokens,
        fit: BoxFit.cover,
        customPath: customPath,
      ),
    ),
  );
}

/// Custom user portrait (e.g. Xinghui art) first when present and readable;
/// otherwise bundled anime art for Asuka/Rei/NERV, degrading smoothly to the
/// painted emblem with bounded decode memory.
class _CharacterImage extends StatelessWidget {
  const _CharacterImage({
    required this.character,
    required this.isDark,
    required this.tokens,
    required this.fit,
    this.customPath,
  });

  final EvaCharacter character;
  final bool isDark;
  final EvaThemeTokens tokens;
  final BoxFit fit;
  final String? customPath;

  @override
  Widget build(BuildContext context) {
    final bundled = Image.asset(
      _avatarAssetFor(character),
      fit: fit,
      cacheWidth: 256,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) =>
          _EmblemFallback(character: character, isDark: isDark, tokens: tokens),
    );
    final path = customPath?.trim();
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: fit,
          cacheWidth: 256,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => bundled,
        );
      }
    }
    return bundled;
  }
}

class _EmblemFallback extends StatelessWidget {
  const _EmblemFallback({required this.character, required this.isDark, required this.tokens});

  final EvaCharacter character;
  final bool isDark;
  final EvaThemeTokens tokens;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          tokens.accentPrimary.withValues(alpha: isDark ? 0.36 : 0.22),
          tokens.accentSecondary.withValues(alpha: isDark ? 0.22 : 0.14),
        ],
      ),
    ),
    child: CustomPaint(
      painter: _EvaEmblemPainter(
        character: character,
        color: tokens.isDark ? const Color(0xFFF8FAFC) : tokens.accentPrimary,
        secondaryColor: tokens.accentSecondary,
      ),
    ),
  );
}

class _EvaSceneAtmospherePainter extends CustomPainter {
  const _EvaSceneAtmospherePainter({
    required this.character,
    required this.isDark,
    required this.primary,
    required this.secondary,
  });

  final EvaCharacter character;
  final bool isDark;
  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = Paint()
      ..shader = RadialGradient(
        center: character == EvaCharacter.asuka
            ? const Alignment(0.75, 0.80)
            : (character == EvaCharacter.nerv ? const Alignment(0.0, -0.75) : const Alignment(-0.65, -0.70)),
        radius: 0.95,
        colors: [
          primary.withValues(alpha: isDark ? 0.20 : 0.14),
          secondary.withValues(alpha: isDark ? 0.10 : 0.07),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, glow);

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = primary.withValues(alpha: isDark ? 0.11 : 0.09);
    if (character == EvaCharacter.asuka) {
      for (var i = 0; i < 4; i++) {
        final offset = i * 24.0;
        canvas.drawLine(
          Offset(size.width * 0.55 + offset, size.height),
          Offset(size.width, size.height * 0.68 + offset),
          line,
        );
      }
    } else if (character == EvaCharacter.nerv) {
      for (double x = 16; x < size.width; x += 63) {
        _drawHex(canvas, Offset(x, 64), 18, line);
      }
    } else {
      canvas.drawCircle(Offset(size.width * 0.85, size.height * 0.16), 62, line);
      canvas.drawCircle(
        Offset(size.width * 0.85, size.height * 0.16),
        92,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..color = secondary.withValues(alpha: isDark ? 0.09 : 0.07),
      );
    }
  }

  void _drawHex(Canvas canvas, Offset center, double r, Paint paint) {
    final path = Path();
    for (var i = 0; i < 6; i++) {
      final a = (60 * i - 30) * math.pi / 180;
      final pt = Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _EvaSceneAtmospherePainter old) =>
      old.character != character || old.isDark != isDark || old.primary != primary || old.secondary != secondary;
}

class _EvaEmblemPainter extends CustomPainter {
  const _EvaEmblemPainter({required this.character, required this.color, required this.secondaryColor});

  final EvaCharacter character;
  final Color color;
  final Color secondaryColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (character == EvaCharacter.asuka) {
      final left = Path()
        ..moveTo(cx - size.width * 0.34, cy - size.height * 0.05)
        ..lineTo(cx - size.width * 0.14, cy - size.height * 0.28)
        ..lineTo(cx - size.width * 0.06, cy + size.height * 0.08)
        ..close();
      final right = Path()
        ..moveTo(cx + size.width * 0.34, cy - size.height * 0.05)
        ..lineTo(cx + size.width * 0.14, cy - size.height * 0.28)
        ..lineTo(cx + size.width * 0.06, cy + size.height * 0.08)
        ..close();
      canvas.drawPath(left, p);
      canvas.drawPath(right, p);
      canvas.drawLine(
        Offset(cx - size.width * 0.22, cy + size.height * 0.22),
        Offset(cx + size.width * 0.22, cy + size.height * 0.22),
        Paint()
          ..color = secondaryColor
          ..strokeWidth = 1.8,
      );
    } else if (character == EvaCharacter.nerv) {
      final tri = Path()
        ..moveTo(cx, cy - size.height * 0.32)
        ..lineTo(cx + size.width * 0.30, cy + size.height * 0.24)
        ..lineTo(cx - size.width * 0.30, cy + size.height * 0.24)
        ..close();
      canvas.drawPath(tri, p);
      canvas.drawCircle(Offset(cx, cy + size.height * 0.05), size.width * 0.09, Paint()..color = secondaryColor);
    } else {
      canvas.drawCircle(Offset(cx, cy), size.width * 0.28, p);
      canvas.drawCircle(Offset(cx, cy), size.width * 0.08, Paint()..color = secondaryColor);
    }
  }

  @override
  bool shouldRepaint(covariant _EvaEmblemPainter old) =>
      old.character != character || old.color != color || old.secondaryColor != secondaryColor;
}
