import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';

/// Unified single ThemeExtension for the EVA Agent visual system.
/// Guarantees 80/15/5 eye-care reading contrast (>= 10:1 primary text contrast)
/// across all three Rebuild-inspired personas and custom `.evapack` themes.
@immutable
class EvaThemeTokens extends ThemeExtension<EvaThemeTokens> {
  const EvaThemeTokens({
    required this.character,
    required this.isDark,
    required this.displayTitle,
    required this.codeBadge,
    required this.emptyGreeting,
    required this.emptySubtitle,
    required this.canvasBg,
    required this.surface,
    required this.surfaceSoft,
    required this.glassFill,
    required this.hairline,
    required this.rimStart,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accentPrimary,
    required this.accentSecondary,
    required this.semanticDanger,
    required this.semanticSuccess,
    required this.semanticWarning,
    required this.sceneTop,
    required this.sceneMid,
    required this.sceneBottom,
    required this.sceneGlow,
    this.bubbleRadius = 18.0,
  });

  final EvaCharacter character;
  final bool isDark;
  final String displayTitle;
  final String codeBadge;
  final String emptyGreeting;
  final String emptySubtitle;
  final Color canvasBg;
  final Color surface;
  final Color surfaceSoft;
  final Color glassFill;
  final Color hairline;
  final Color rimStart;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accentPrimary;
  final Color accentSecondary;
  final Color semanticDanger;
  final Color semanticSuccess;
  final Color semanticWarning;
  final Color sceneTop;
  final Color sceneMid;
  final Color sceneBottom;
  final Color sceneGlow;
  final double bubbleRadius;

  String hiveTitle({bool standard = false}) {
    if (standard) return '多模型协作';
    return switch (character) {
      EvaCharacter.asuka => 'NERV · 贰号机指挥部',
      EvaCharacter.rei => 'NERV · 零号机指挥部',
      EvaCharacter.nerv => 'NERV · MAGI 指挥部',
    };
  }

  LinearGradient get userBubbleGradient {
    final hsl = HSLColor.fromColor(accentPrimary);
    final start = hsl.withLightness((hsl.lightness + (isDark ? 0.05 : 0.06)).clamp(0.18, 0.72)).toColor();
    final end = hsl.withLightness((hsl.lightness - (isDark ? 0.07 : 0.06)).clamp(0.14, 0.60)).toColor();
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [start, end],
    );
  }

  /// Reads the active [EvaThemeTokens] from [ThemeData.extensions], falling back
  /// cleanly to the current brightness's default palette.
  static EvaThemeTokens of(BuildContext context) {
    final ext = Theme.of(context).extension<EvaThemeTokens>();
    if (ext != null) return ext;
    return resolve(EvaCharacter.asuka, isDark: Theme.of(context).brightness == Brightness.dark);
  }

  static String characterLabel(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '明日香 · 贰号机',
    EvaCharacter.rei => '绫波丽 · 零号机',
    EvaCharacter.nerv => 'NERV 综合指挥',
  };

  static String characterShortLabel(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => '明日香',
    EvaCharacter.rei => '绫波丽',
    EvaCharacter.nerv => 'NERV',
  };

  static Color characterSwatch(EvaCharacter c, {InstalledEvaPack? pack, bool isDark = false}) {
    final override = isDark ? (pack?.manifest.accentDark ?? pack?.manifest.accentLight) : (pack?.manifest.accentLight ?? pack?.manifest.accentDark);
    if (override != null) return override;
    return switch (c) {
      EvaCharacter.asuka => const Color(0xFFD94230),
      EvaCharacter.rei => const Color(0xFF2563EB),
      EvaCharacter.nerv => const Color(0xFFD98E2B),
    };
  }

  static EvaThemeTokens resolve(EvaCharacter character, {required bool isDark, InstalledEvaPack? pack}) {
    final base = switch (character) {
      EvaCharacter.asuka => _asuka(isDark: isDark),
      EvaCharacter.rei => _rei(isDark: isDark),
      EvaCharacter.nerv => _nerv(isDark: isDark),
    };
    if (pack == null) return base;
    final m = pack.manifest;
    final accent = isDark ? (m.accentDark ?? m.accentLight) : (m.accentLight ?? m.accentDark);
    return base.copyWith(
      displayTitle: m.name,
      emptyGreeting: m.greeting ?? base.emptyGreeting,
      emptySubtitle: m.subtitle ?? '${base.codeBadge} · ${m.name}',
      accentPrimary: accent ?? base.accentPrimary,
      sceneGlow: accent ?? base.sceneGlow,
      rimStart: accent?.withValues(alpha: isDark ? 0.30 : 0.24) ?? base.rimStart,
      bubbleRadius: m.bubbleRadius ?? base.bubbleRadius,
    );
  }

  static EvaThemeTokens _asuka({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.asuka,
    isDark: isDark,
    displayTitle: 'EVA-02 明日香',
    codeBadge: 'UNIT-02',
    emptyGreeting: '贰号机同步就绪，下达指令吧',
    emptySubtitle: 'UNIT-02 SORYU · 同步率稳定，随时投入执行',
    canvasBg: isDark ? const Color(0xFF0B101D) : const Color(0xFFF8F6F1),
    surface: isDark ? const Color(0xFF131B2E) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF1A243B) : const Color(0xFFF1EDE5),
    glassFill: isDark
        ? const Color(0xFF121A2C).withValues(alpha: 0.88)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.92),
    hairline: isDark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFF171A21).withValues(alpha: 0.08),
    rimStart: isDark
        ? const Color(0xFFE5483B).withValues(alpha: 0.28)
        : const Color(0xFFD94230).withValues(alpha: 0.22),
    textPrimary: isDark ? const Color(0xFFF3F5FA) : const Color(0xFF151821),
    textSecondary: isDark ? const Color(0xFF98A4BC) : const Color(0xFF5A6270),
    textMuted: isDark ? const Color(0xFF697691) : const Color(0xFF828A98),
    accentPrimary: isDark ? const Color(0xFFE5483B) : const Color(0xFFD94230),
    accentSecondary: isDark ? const Color(0xFFEE9B38) : const Color(0xFFE08D2B),
    semanticDanger: isDark ? const Color(0xFFFF5A6E) : const Color(0xFFC82832),
    semanticSuccess: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
    semanticWarning: isDark ? const Color(0xFFF5A623) : const Color(0xFFD97706),
    sceneTop: isDark ? const Color(0xFF0D1324) : const Color(0xFFFAF8F4),
    sceneMid: isDark ? const Color(0xFF0A0F1C) : const Color(0xFFF6F3EC),
    sceneBottom: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1ECE3),
    sceneGlow: isDark ? const Color(0xFFE5483B) : const Color(0xFFE08D2B),
  );

  static EvaThemeTokens _rei({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.rei,
    isDark: isDark,
    displayTitle: 'EVA-00 绫波丽',
    codeBadge: 'UNIT-00',
    emptyGreeting: '神经链路已连接，请告诉我你的需求',
    emptySubtitle: 'UNIT-00 AYANAMI · 月夜清冷静谧模式',
    canvasBg: isDark ? const Color(0xFF080D1A) : const Color(0xFFF5F8FC),
    surface: isDark ? const Color(0xFF10192B) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF17243D) : const Color(0xFFE9EFF8),
    glassFill: isDark
        ? const Color(0xFF0F1A2E).withValues(alpha: 0.88)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.92),
    hairline: isDark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFF0F172A).withValues(alpha: 0.08),
    rimStart: isDark
        ? const Color(0xFF60A5FA).withValues(alpha: 0.26)
        : const Color(0xFF2563EB).withValues(alpha: 0.22),
    textPrimary: isDark ? const Color(0xFFF1F5FB) : const Color(0xFF0F172A),
    textSecondary: isDark ? const Color(0xFF9AA9C0) : const Color(0xFF475569),
    textMuted: isDark ? const Color(0xFF667996) : const Color(0xFF7B8BA3),
    accentPrimary: isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB),
    accentSecondary: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
    semanticDanger: isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
    semanticSuccess: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
    semanticWarning: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
    sceneTop: isDark ? const Color(0xFF0B1426) : const Color(0xFFF7FAFE),
    sceneMid: isDark ? const Color(0xFF080E1B) : const Color(0xFFF1F5FB),
    sceneBottom: isDark ? const Color(0xFF101C33) : const Color(0xFFE7EFF9),
    sceneGlow: isDark ? const Color(0xFF38BDF8) : const Color(0xFF2563EB),
  );

  static EvaThemeTokens _nerv({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.nerv,
    isDark: isDark,
    displayTitle: 'NERV 综合指挥',
    codeBadge: 'MAGI · 03',
    emptyGreeting: 'MAGI 三联系统在线，等待指挥指令',
    emptySubtitle: 'MELCHIOR · BALTHASAR · CASPER 全模块就绪',
    canvasBg: isDark ? const Color(0xFF0C111C) : const Color(0xFFF4F2EC),
    surface: isDark ? const Color(0xFF151C2B) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF1E273A) : const Color(0xFFEAE6DC),
    glassFill: isDark
        ? const Color(0xFF141B29).withValues(alpha: 0.88)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.92),
    hairline: isDark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFF1E222B).withValues(alpha: 0.08),
    rimStart: isDark
        ? const Color(0xFFEB9E38).withValues(alpha: 0.28)
        : const Color(0xFFD98E2B).withValues(alpha: 0.22),
    textPrimary: isDark ? const Color(0xFFF1F4F9) : const Color(0xFF161922),
    textSecondary: isDark ? const Color(0xFF9AA6BA) : const Color(0xFF525A68),
    textMuted: isDark ? const Color(0xFF6C798F) : const Color(0xFF7D8594),
    accentPrimary: isDark ? const Color(0xFFEB9E38) : const Color(0xFFD98E2B),
    accentSecondary: isDark ? const Color(0xFFE5483B) : const Color(0xFFD94230),
    semanticDanger: isDark ? const Color(0xFFFF5A6E) : const Color(0xFFC82832),
    semanticSuccess: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
    semanticWarning: isDark ? const Color(0xFFF5A623) : const Color(0xFFD97706),
    sceneTop: isDark ? const Color(0xFF101726) : const Color(0xFFF6F4EE),
    sceneMid: isDark ? const Color(0xFF0C111C) : const Color(0xFFF2EFE8),
    sceneBottom: isDark ? const Color(0xFF131A29) : const Color(0xFFEBE7DD),
    sceneGlow: isDark ? const Color(0xFFEB9E38) : const Color(0xFFD98E2B),
  );

  @override
  EvaThemeTokens copyWith({
    EvaCharacter? character,
    bool? isDark,
    String? displayTitle,
    String? codeBadge,
    String? emptyGreeting,
    String? emptySubtitle,
    Color? canvasBg,
    Color? surface,
    Color? surfaceSoft,
    Color? glassFill,
    Color? hairline,
    Color? rimStart,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accentPrimary,
    Color? accentSecondary,
    Color? semanticDanger,
    Color? semanticSuccess,
    Color? semanticWarning,
    Color? sceneTop,
    Color? sceneMid,
    Color? sceneBottom,
    Color? sceneGlow,
    double? bubbleRadius,
  }) => EvaThemeTokens(
    character: character ?? this.character,
    isDark: isDark ?? this.isDark,
    displayTitle: displayTitle ?? this.displayTitle,
    codeBadge: codeBadge ?? this.codeBadge,
    emptyGreeting: emptyGreeting ?? this.emptyGreeting,
    emptySubtitle: emptySubtitle ?? this.emptySubtitle,
    canvasBg: canvasBg ?? this.canvasBg,
    surface: surface ?? this.surface,
    surfaceSoft: surfaceSoft ?? this.surfaceSoft,
    glassFill: glassFill ?? this.glassFill,
    hairline: hairline ?? this.hairline,
    rimStart: rimStart ?? this.rimStart,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accentPrimary: accentPrimary ?? this.accentPrimary,
    accentSecondary: accentSecondary ?? this.accentSecondary,
    semanticDanger: semanticDanger ?? this.semanticDanger,
    semanticSuccess: semanticSuccess ?? this.semanticSuccess,
    semanticWarning: semanticWarning ?? this.semanticWarning,
    sceneTop: sceneTop ?? this.sceneTop,
    sceneMid: sceneMid ?? this.sceneMid,
    sceneBottom: sceneBottom ?? this.sceneBottom,
    sceneGlow: sceneGlow ?? this.sceneGlow,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
  );

  @override
  EvaThemeTokens lerp(covariant ThemeExtension<EvaThemeTokens>? other, double t) {
    if (other is! EvaThemeTokens) return this;
    return EvaThemeTokens(
      character: t < 0.5 ? character : other.character,
      isDark: t < 0.5 ? isDark : other.isDark,
      displayTitle: t < 0.5 ? displayTitle : other.displayTitle,
      codeBadge: t < 0.5 ? codeBadge : other.codeBadge,
      emptyGreeting: t < 0.5 ? emptyGreeting : other.emptyGreeting,
      emptySubtitle: t < 0.5 ? emptySubtitle : other.emptySubtitle,
      canvasBg: Color.lerp(canvasBg, other.canvasBg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSoft: Color.lerp(surfaceSoft, other.surfaceSoft, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      rimStart: Color.lerp(rimStart, other.rimStart, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accentPrimary: Color.lerp(accentPrimary, other.accentPrimary, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      semanticDanger: Color.lerp(semanticDanger, other.semanticDanger, t)!,
      semanticSuccess: Color.lerp(semanticSuccess, other.semanticSuccess, t)!,
      semanticWarning: Color.lerp(semanticWarning, other.semanticWarning, t)!,
      sceneTop: Color.lerp(sceneTop, other.sceneTop, t)!,
      sceneMid: Color.lerp(sceneMid, other.sceneMid, t)!,
      sceneBottom: Color.lerp(sceneBottom, other.sceneBottom, t)!,
      sceneGlow: Color.lerp(sceneGlow, other.sceneGlow, t)!,
      bubbleRadius: lerpDouble(bubbleRadius, other.bubbleRadius, t) ?? bubbleRadius,
    );
  }
}
