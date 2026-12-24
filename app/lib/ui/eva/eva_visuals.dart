import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../performance/performance_state.dart' show performanceDefaultsProvider;
import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_painters.dart';
import 'eva_theme.dart';

export 'eva_character_card.dart' show EvaCharacterPreviewCard;

const _duoAvatarAsset = 'assets/eva/asuka-avatar.jpg';
const evaGalleryLightBgAsset = 'assets/eva/asuka-wallpaper-light.jpg';
const evaGalleryDarkBgAsset = 'assets/eva/nerv-command-dark-bg.jpg';
const evaClassicLightHeroAsset = 'assets/eva/nerv-archive-hero-banner.jpg';
const evaGalleryLightHeroAsset = 'assets/eva/nerv-beach-light-hero-banner.jpg';
const evaGalleryDarkHeroAsset = 'assets/eva/nerv-command-dark-bg.jpg';
const evaSilhouetteLightHeroAsset = 'assets/eva/nerv-silhouette-hero-banner.jpg';
const evaBeachLightHeroAsset = 'assets/eva/nerv-beach-light-hero-banner.jpg';
const evaBeachLightBgAsset = 'assets/eva/asuka-wallpaper-light.jpg';
const evaBeachDarkBgAsset = 'assets/eva/asuka-wallpaper-dark.jpg';

/// Resolves the active built-in Light or Dark paired full-screen wallpaper asset.
String evaBundledBgAsset(EvaUiState state, {required bool isDark}) => switch (state.bgPreset) {
  EvaBgPreset.gallery => isDark ? evaGalleryDarkBgAsset : evaGalleryLightBgAsset,
  EvaBgPreset.silhouette => isDark ? evaGalleryDarkBgAsset : evaSilhouetteLightHeroAsset,
  EvaBgPreset.classic => isDark ? evaGalleryDarkBgAsset : evaClassicLightHeroAsset,
  EvaBgPreset.beach => isDark ? evaBeachDarkBgAsset : evaBeachLightBgAsset,
};

/// Resolves the top-padded zero-clip hero banner image for White Home & Welcome headers.
(ImageProvider, Alignment) evaHeroBannerProvider(EvaUiState state, {required bool isDark, int cacheWidth = 1080}) {
  final custom = state.customBgFor(isDark: isDark);
  if (custom != null && custom.isNotEmpty) {
    final f = File(custom);
    if (f.existsSync()) return (ResizeImage(FileImage(f), width: cacheWidth), const Alignment(0, -0.58));
  }
  final packWp = state.activePack?.wallpaperFor(isDark: isDark);
  if (packWp != null && packWp.isNotEmpty) {
    final f = File(packWp);
    if (f.existsSync()) return (ResizeImage(FileImage(f), width: cacheWidth), const Alignment(0, -0.58));
  }
  return switch (state.bgPreset) {
    EvaBgPreset.gallery => (
      ResizeImage(AssetImage(isDark ? evaGalleryDarkHeroAsset : evaBeachLightHeroAsset), width: cacheWidth),
      isDark ? const Alignment(0, -0.52) : Alignment.topCenter,
    ),
    EvaBgPreset.silhouette => (
      ResizeImage(AssetImage(isDark ? evaGalleryDarkHeroAsset : evaSilhouetteLightHeroAsset), width: cacheWidth),
      isDark ? const Alignment(0, -0.52) : Alignment.bottomCenter,
    ),
    EvaBgPreset.classic => (
      ResizeImage(AssetImage(isDark ? evaGalleryDarkHeroAsset : evaClassicLightHeroAsset), width: cacheWidth),
      isDark ? const Alignment(0, -0.52) : Alignment.bottomCenter,
    ),
    EvaBgPreset.beach => (
      ResizeImage(AssetImage(isDark ? evaBeachDarkBgAsset : evaBeachLightHeroAsset), width: cacheWidth),
      isDark ? const Alignment(0, -0.52) : Alignment.topCenter,
    ),
  };
}

/// Resolves the independent chat-room backdrop image (custom gallery photo > chat preset > home wallpaper).
/// Returns null when the user explicitly chose `'none'` (pure solid linen/obsidian chat backdrop).
ImageProvider? evaChatBackgroundImageProvider(EvaUiState state, {required bool isDark, int cacheWidth = 960}) {
  if (!state.effectiveShowChatBg) return null;
  final customChat = state.customChatBgPath;
  if (customChat != null && customChat.isNotEmpty) {
    final f = File(customChat);
    if (f.existsSync()) return ResizeImage(FileImage(f), width: cacheWidth);
  }
  final preset = state.chatBgPreset;
  if (preset != null && preset.isNotEmpty) {
    final asset = switch (preset) {
      'none' => null,
      'beach_light' => evaBeachLightBgAsset,
      'beach_dark' => evaBeachDarkBgAsset,
      'archive_light' => evaClassicLightHeroAsset,
      'command_dark' => evaGalleryDarkBgAsset,
      'silhouette' => evaSilhouetteLightHeroAsset,
      _ => null,
    };
    if (asset == null) return null;
    return ResizeImage(AssetImage(asset), width: cacheWidth);
  }
  return evaBackgroundImageProvider(state, isDark: isDark, cacheWidth: cacheWidth);
}

/// Resolves the centered portrait inside the Dark Home Cadillac 9K OLED radial tachometer dial.
(ImageProvider, Alignment) evaCadillacDialHeroProvider(EvaUiState state, {int cacheWidth = 720}) {
  final custom = state.customBgFor(isDark: true);
  if (custom != null && custom.isNotEmpty) {
    final f = File(custom);
    if (f.existsSync()) return (ResizeImage(FileImage(f), width: cacheWidth), const Alignment(0, -0.52));
  }
  final packWp = state.activePack?.wallpaperFor(isDark: true);
  if (packWp != null && packWp.isNotEmpty) {
    final f = File(packWp);
    if (f.existsSync()) return (ResizeImage(FileImage(f), width: cacheWidth), const Alignment(0, -0.52));
  }
  final asset = state.bgPreset == EvaBgPreset.beach ? evaBeachDarkBgAsset : evaGalleryDarkHeroAsset;
  return (ResizeImage(AssetImage(asset), width: cacheWidth), const Alignment(0, -0.58));
}

/// Resolves the active background [ImageProvider] for Light or Dark mode:
/// custom Light/Dark photo > active `.evapack` wallpaper > built-in paired gallery/beach artwork.
ImageProvider evaBackgroundImageProvider(EvaUiState state, {required bool isDark, int cacheWidth = 960}) {
  final custom = state.customBgFor(isDark: isDark);
  if (custom != null && custom.isNotEmpty) {
    final f = File(custom);
    if (f.existsSync()) return ResizeImage(FileImage(f), width: cacheWidth);
  }
  final packWp = state.activePack?.wallpaperFor(isDark: isDark);
  if (packWp != null && packWp.isNotEmpty) {
    final f = File(packWp);
    if (f.existsSync()) return ResizeImage(FileImage(f), width: cacheWidth);
  }
  return ResizeImage(AssetImage(evaBundledBgAsset(state, isDark: isDark)), width: cacheWidth);
}

/// Resolves the active avatar image (custom portrait > active `.evapack` > bundled 02x00 avatar).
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
  return ResizeImage(const AssetImage(_duoAvatarAsset), width: 192);
}

/// Full-bleed paired Light/Dark EVA scene behind the chat.
/// Automatically switches between crisp Light-mode art and Obsidian Dark-mode art
/// when the Android system theme changes, while guaranteeing >= 10:1 reading contrast.
class EvaSceneBackdrop extends ConsumerWidget {
  const EvaSceneBackdrop({super.key, required this.state, required this.isDark, this.dimmed = false});

  final EvaUiState state;
  final bool isDark;
  final bool dimmed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    if (!evaUiBuild || !state.effectiveShowChatBg || highContrast) return const SizedBox.shrink();
    final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    final pack = state.activePack;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: pack);
    final chatBgImg = evaChatBackgroundImageProvider(state, isDark: isDark, cacheWidth: 720);
    if (chatBgImg == null) return const SizedBox.shrink();
    final userWp = state.chatBgOpacity.clamp(0.15, 1.0);
    // Eye-care contrast law: maintain crisp ultra-clean reading veil once messages arrive.
    final veil = dimmed
        ? (isDark ? (0.62 + (1.0 - userWp) * 0.28) : (0.64 + (1.0 - userWp) * 0.28)).clamp(0.54, 0.92)
        : (isDark ? (0.34 + (1.0 - userWp) * 0.30) : (0.28 + (1.0 - userWp) * 0.30)).clamp(0.24, 0.85);
    final wpOpacity = dimmed ? (userWp * (isDark ? 0.56 : 0.48)).clamp(0.12, 0.72) : (userWp * 0.88).clamp(0.22, 0.92);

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
                  child: Image(
                    image: chatBgImg,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.18),
                    filterQuality: FilterQuality.low,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                  ),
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

/// Empty-chat hero badge in crisp NERV editorial style (steps aside on first message; 0 FPS idle).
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
      _float ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));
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
    final badgeText = widget.agentTag != null && widget.agentTag!.trim().isNotEmpty
        ? '02×00 · ${widget.agentTag!.trim().toUpperCase()}'
        : 'NERV // 02×00';

    Widget card = Container(
      constraints: const BoxConstraints(maxWidth: 292),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.accentPrimary.withValues(alpha: isDark ? 0.45 : 0.28), width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PortraitAvatar(size: 46, state: widget.state, isDark: isDark, tokens: tokens),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EvaModeBadge(tokens: tokens, labelOverride: badgeText),
                const SizedBox(height: 4),
                Text(
                  tokens.emptyGreeting,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (_float != null && _shouldFloat) {
      card = AnimatedBuilder(
        animation: _float!,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, math.sin(_float!.value * math.pi) * -2.5),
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

/// Runtime status chip showing live execution state.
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
      EvaExpressionMood.think => (tokens.accentPrimary, Icons.psychology_alt_outlined, '神经链路高速推演中'),
      EvaExpressionMood.work => (tokens.accentSecondary, Icons.handyman_outlined, '作战工具执行中'),
      EvaExpressionMood.alert => (tokens.semanticWarning, Icons.priority_high_rounded, '等待指挥官确认'),
      EvaExpressionMood.error => (tokens.semanticDanger, Icons.error_outline_rounded, '同步异常 · 待处理'),
      EvaExpressionMood.compact => (tokens.accentSecondary, Icons.compress_rounded, '正在智能压缩上下文'),
      EvaExpressionMood.done => (tokens.semanticSuccess, Icons.check_circle_outline_rounded, '本轮指令已完成'),
      EvaExpressionMood.sleep => (tokens.textMuted, Icons.bedtime_outlined, '待机休眠中'),
      EvaExpressionMood.idle => (tokens.accentPrimary, Icons.bolt_outlined, '同步就绪'),
    };

    final activeWork =
        mood == EvaExpressionMood.think || mood == EvaExpressionMood.work || mood == EvaExpressionMood.compact;

    return Semantics(
      container: true,
      label: '${tokens.displayTitle}：$phrase',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: tokens.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: activeWork ? accent.withValues(alpha: isDark ? 0.55 : 0.36) : tokens.hairline,
              width: 0.85,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              EvaHazardStripe(width: 14, height: 8, color: accent),
              const SizedBox(width: 6),
              Icon(icon, size: 13, color: accent),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  '${tokens.codeBadge} · $phrase',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
          borderRadius: BorderRadius.circular(5),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
            decoration: BoxDecoration(
              color: active ? tokens.accentPrimary.withValues(alpha: isDark ? 0.22 : 0.12) : tokens.surface,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: active ? tokens.accentPrimary : tokens.hairline,
                width: active ? 1.0 : 0.75,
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
    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
    decoration: BoxDecoration(
      color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.20 : 0.10),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.52 : 0.34), width: 0.75),
    ),
    child: Text(
      labelOverride ?? tokens.codeBadge,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 9.8,
        fontWeight: FontWeight.w800,
        color: tokens.accentPrimary,
        letterSpacing: 0.7,
      ),
    ),
  );
}

class _PortraitAvatar extends StatelessWidget {
  const _PortraitAvatar({
    required this.size,
    required this.state,
    required this.isDark,
    required this.tokens,
  });

  final double size;
  final EvaUiState state;
  final bool isDark;
  final EvaThemeTokens tokens;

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
        colors: [tokens.accentPrimary.withValues(alpha: 0.90), tokens.accentSecondary.withValues(alpha: 0.80)],
      ),
    ),
    child: ClipOval(
      child: Image(
        image: evaAvatarImageProvider(state),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => DecoratedBox(
          decoration: BoxDecoration(color: tokens.surfaceSoft),
          child: CustomPaint(
            painter: EvaEmblemPainter(
              character: tokens.character,
              color: tokens.accentPrimary,
              secondaryColor: tokens.accentSecondary,
            ),
          ),
        ),
      ),
    ),
  );
}
