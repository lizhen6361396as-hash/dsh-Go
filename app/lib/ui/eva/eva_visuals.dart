import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../performance/performance_state.dart' show performanceDefaultsProvider;
import '../../state/eva_ui_state.dart';
import 'eva_painters.dart';
import 'eva_theme.dart';

const _asukaAvatarAsset = 'assets/eva/asuka-avatar.jpg';
const _reiAvatarAsset = 'assets/eva/rei-avatar.jpg';
const _nervAvatarAsset = 'assets/eva/nerv-avatar.jpg';

const _asukaWallpaperLightAsset = 'assets/eva/asuka-wallpaper-light.jpg';
const _asukaWallpaperDarkAsset = 'assets/eva/asuka-wallpaper-dark.jpg';
const _reiWallpaperLightAsset = 'assets/rei-wallpaper-light.jpg';
const _reiWallpaperDarkAsset = 'assets/rei-wallpaper-dark.jpg';
const _nervWallpaperLightAsset = 'assets/eva/nerv-wallpaper-light.jpg';
const _nervWallpaperDarkAsset = 'assets/eva/nerv-wallpaper-dark.jpg';

String _avatarAssetFor(EvaCharacter character) => switch (character) {
  EvaCharacter.asuka => _asukaAvatarAsset,
  EvaCharacter.rei => _reiAvatarAsset,
  EvaCharacter.nerv => _nervAvatarAsset,
};

String _wallpaperAssetFor(EvaCharacter character, {required bool isDark}) => switch (character) {
  EvaCharacter.asuka => isDark ? _asukaWallpaperDarkAsset : _asukaWallpaperLightAsset,
  EvaCharacter.rei => isDark ? _reiWallpaperDarkAsset : _reiWallpaperLightAsset,
  EvaCharacter.nerv => isDark ? _nervWallpaperDarkAsset : _nervWallpaperLightAsset,
};

/// Resolves the active character avatar image (custom portrait > active `.evapack` > built-in mature portrait).
ImageProvider evaAvatarImageProvider(EvaUiState state) {
  final custom = state.customPortraitPath;
  if (custom != null && custom.isNotEmpty) {
    final f = File(custom);
    if (f.existsSync()) return ResizeImage(FileImage(f), width: 192);
  }
  final packAvatar = state.activePack?.avatarMainPath;
  if (packAvatar != null && packAvatar.isNotEmpty) {
    final f = File(packAvatar);
    if (f.existsSync()) return ResizeImage(FileImage(f), width: 192);
  }
  return ResizeImage(AssetImage(_avatarAssetFor(state.character)), width: 192);
}

/// Full-bleed EVA scene behind the chat. Standard mode, Focus Reading mode,
/// system high-contrast mode, and the scene switch all yield 100% cleanly.
/// Smoothly deepens its eye-care reading veil over 300ms when messages appear.
class EvaSceneBackdrop extends ConsumerWidget {
  const EvaSceneBackdrop({super.key, required this.state, required this.isDark, this.dimmed = false});

  final EvaUiState state;
  final bool isDark;
  final bool dimmed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    if (!evaUiBuild || !state.effectiveShowScene || highContrast) return const SizedBox.shrink();
    final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    final pack = state.activePack;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: pack);
    final userWp = state.wallpaperOpacity.clamp(0.25, 1.0);
    // Eye-care contrast law: preserve >= 22% reading veil while honoring user wallpaper visibility slider.
    final veil = dimmed
        ? (isDark ? (0.34 + (1.0 - userWp) * 0.34) : (0.24 + (1.0 - userWp) * 0.38)).clamp(0.24, 0.72)
        : (isDark ? 0.22 : 0.16);
    final wpOpacity = dimmed ? (userWp * (isDark ? 0.68 : 0.56)).clamp(0.22, 0.78) : (userWp * 0.88).clamp(0.38, 0.92);
    final packWp = pack?.wallpaperFor(isDark: isDark);

    Widget wallpaperLayer() {
      final fallback = Image.asset(
        _wallpaperAssetFor(tokens.character, isDark: isDark),
        fit: BoxFit.cover,
        cacheWidth: 720,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
      );
      if (packWp != null && packWp.isNotEmpty) {
        final file = File(packWp);
        if (file.existsSync()) {
          return Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 1080,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => fallback,
          );
        }
      }
      return fallback;
    }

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
              if (!lightweight)
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  opacity: wpOpacity,
                  child: wallpaperLayer(),
                ),
              if (!lightweight)
                CustomPaint(
                  painter: EvaSceneAtmospherePainter(
                    character: tokens.character,
                    isDark: isDark,
                    primary: tokens.accentPrimary,
                    secondary: tokens.accentSecondary,
                  ),
                ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                color: tokens.canvasBg.withValues(alpha: veil),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Empty-chat hero card with 85% clear visual presence on blank sessions that
/// steps aside cleanly as soon as messages arrive.
/// Respects Focus Reading mode, Reduced Motion, Lightweight eco tier,
/// TickerMode visibility, and background app lifecycle (0 FPS idle).
class EvaWelcomeHero extends ConsumerStatefulWidget {
  const EvaWelcomeHero({super.key, required this.state, this.agentTag});

  final EvaUiState state;
  final String? agentTag;

  @override
  ConsumerState<EvaWelcomeHero> createState() => _EvaWelcomeHeroState();
}

class _EvaWelcomeHeroState extends ConsumerState<EvaWelcomeHero>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _float;
  bool _appActive = true;
  bool _tickerEnabled = true;
  bool _reduceMotion = false;
  bool _lightweight = false;

  bool get _shouldFloat =>
      evaUiBuild &&
      widget.state.effectiveEnableMotion &&
      widget.state.effectiveShowPortrait &&
      _appActive &&
      _tickerEnabled &&
      !_reduceMotion &&
      !_lightweight;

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
    final lw = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    if (_lightweight != lw) {
      _lightweight = lw;
      _syncMotion();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pack = widget.state.activePack;
    final tokens = EvaThemeTokens.resolve(widget.state.character, isDark: isDark, pack: pack);
    final size = MediaQuery.sizeOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    final compact = keyboardOpen || size.height < 640 || (size.width < 370 && textScale >= 1.2);
    final badgeText = widget.agentTag != null && widget.agentTag!.trim().isNotEmpty
        ? '${tokens.codeBadge} · ${widget.agentTag!.trim()}'
        : (pack != null ? '${tokens.codeBadge} · EVAPACK' : tokens.codeBadge);
    final portraitOverride =
        widget.state.customPortraitPath ?? pack?.portraitWelcomePath ?? pack?.avatarMainPath;

    Widget card = Container(
      constraints: BoxConstraints(maxWidth: compact ? 296 : 268),
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
          : const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(compact ? 18 : 22),
        border: Border.all(color: tokens.rimStart, width: 0.9),
        boxShadow: lw
            ? null
            : [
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
                  size: 50,
                  character: tokens.character,
                  isDark: isDark,
                  tokens: tokens,
                  customPath: portraitOverride,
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
                        pack?.name ?? EvaThemeTokens.characterLabel(tokens.character),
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
                  size: 92,
                  character: tokens.character,
                  isDark: isDark,
                  tokens: tokens,
                  customPath: portraitOverride,
                ),
                const SizedBox(height: 10),
                EvaModeBadge(tokens: tokens, labelOverride: badgeText),
                const SizedBox(height: 6),
                Text(
                  pack?.name ?? EvaThemeTokens.characterLabel(tokens.character),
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

/// 8-state runtime character mood chip powered by `.evapack` expressions
/// (`idle / think / work / done / error / alert / compact / sleep`).
/// Never renders in Standard mode; never overlaps text.
class EvaRunStatusChip extends StatelessWidget {
  const EvaRunStatusChip({super.key, required this.state, required this.mood});

  final EvaUiState state;
  final EvaExpressionMood mood;

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild || !state.isEva) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pack = state.activePack;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: pack);
    final (accent, icon, phrase) = switch (mood) {
      EvaExpressionMood.think => (tokens.accentPrimary, Icons.psychology_alt_outlined, _thinkPhrase(state.character)),
      EvaExpressionMood.work => (tokens.accentSecondary, Icons.handyman_outlined, _workPhrase(state.character)),
      EvaExpressionMood.alert => (tokens.semanticWarning, Icons.priority_high_rounded, '等待指挥官确认'),
      EvaExpressionMood.error => (tokens.semanticDanger, Icons.error_outline_rounded, '同步异常 · 待处理'),
      EvaExpressionMood.compact => (tokens.accentSecondary, Icons.compress_rounded, '正在智能压缩上下文'),
      EvaExpressionMood.done => (tokens.semanticSuccess, Icons.check_circle_outline_rounded, '本轮指令已完成'),
      EvaExpressionMood.sleep => (tokens.textMuted, Icons.bedtime_outlined, '待机休眠中'),
      EvaExpressionMood.idle => (tokens.accentPrimary, Icons.bolt_outlined, '同步就绪'),
    };
    final exprPath = pack?.expressionFor(mood) ?? state.customPortraitPath;
    // Alert/error states always pair explicit icon + semantic border (never color alone).
    final showSemanticIcon = mood == EvaExpressionMood.error || mood == EvaExpressionMood.alert;

    return Semantics(
      container: true,
      label: '${tokens.displayTitle}：$phrase',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 3, 10, 3),
          decoration: BoxDecoration(
            color: tokens.glassFill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: accent.withValues(alpha: showSemanticIcon ? 0.72 : (isDark ? 0.45 : 0.34)),
              width: showSemanticIcon ? 1.15 : 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: _CharacterImage(
                    character: tokens.character,
                    isDark: isDark,
                    tokens: tokens,
                    fit: BoxFit.cover,
                    customPath: exprPath,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (showSemanticIcon) ...[
                Icon(icon, size: 13, color: accent),
                const SizedBox(width: 3),
              ],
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

  static String _thinkPhrase(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '贰号机高速推演中',
    EvaCharacter.rei => '神经链路分析中',
    EvaCharacter.nerv => 'MAGI 联合演算中',
  };

  static String _workPhrase(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '执行战术工具中',
    EvaCharacter.rei => '工具链路运行中',
    EvaCharacter.nerv => '指挥模块执行中',
  };
}

/// One-tap Focus Reading toggle chip: instantly zeros wallpaper & motion for pure reading.
class EvaFocusModeButton extends ConsumerWidget {
  const EvaFocusModeButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final state = ref.watch(evaUiProvider);
    if (!state.isEva) return const SizedBox.shrink();
    final active = state.focusReading;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: state.activePack);
    return Semantics(
      button: true,
      toggled: active,
      label: active ? '退出专注阅读模式' : '开启专注阅读模式',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => ref.read(evaUiProvider.notifier).toggleFocusReading(),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: active ? tokens.accentPrimary.withValues(alpha: isDark ? 0.24 : 0.14) : tokens.glassFill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: active ? tokens.accentPrimary : tokens.hairline,
                width: active ? 1.1 : 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active ? Icons.chrome_reader_mode_rounded : Icons.chrome_reader_mode_outlined,
                  size: 13.5,
                  color: active ? tokens.accentPrimary : tokens.textSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  active ? '专注中' : '专注阅读',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? tokens.accentPrimary : tokens.textSecondary,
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

/// Character preview used by appearance & capabilities pages.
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
                  color: Colors.black.withValues(alpha: 0.54),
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
              SizedBox(height: 62, width: double.infinity, child: previewThumb),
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
      painter: EvaEmblemPainter(
        character: character,
        color: tokens.isDark ? const Color(0xFFF8FAFC) : tokens.accentPrimary,
        secondaryColor: tokens.accentSecondary,
      ),
    ),
  );
}
