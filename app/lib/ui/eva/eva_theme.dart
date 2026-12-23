import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';

/// Visual tokens for the EVA Agent variant. Only the EVA mode resolves tokens;
/// Standard mode bypasses every decoration in the chat and settings layers.
class EvaThemeTokens {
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

  static Color characterSwatch(EvaCharacter c) => switch (c) {
    EvaCharacter.asuka => const Color(0xFFE63946),
    EvaCharacter.rei => const Color(0xFF0284C7),
    EvaCharacter.nerv => const Color(0xFFF0B43C),
  };

  static EvaThemeTokens resolve(EvaCharacter character, {required bool isDark}) => switch (character) {
    EvaCharacter.asuka => _asuka(isDark: isDark),
    EvaCharacter.rei => _rei(isDark: isDark),
    EvaCharacter.nerv => _nerv(isDark: isDark),
  };

  static EvaThemeTokens _asuka({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.asuka,
    isDark: isDark,
    displayTitle: 'EVA-02 明日香',
    codeBadge: 'UNIT-02',
    emptyGreeting: '贰号机待命，有什么难题快说吧',
    emptySubtitle: 'UNIT-02 SORYU · 同步率稳定，随时投入执行',
    canvasBg: isDark ? const Color(0xFF0E0A0C) : const Color(0xFFFAF6F4),
    surface: isDark ? const Color(0xFF1A1215) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF261B1F) : const Color(0xFFF3EAE6),
    glassFill: isDark
        ? const Color(0xFF1B1316).withValues(alpha: 0.88)
        : const Color(0xFFFFFDFC).withValues(alpha: 0.90),
    hairline: isDark
        ? const Color(0xFFFF8C2E).withValues(alpha: 0.16)
        : const Color(0xFF7F1D1D).withValues(alpha: 0.14),
    rimStart: isDark
        ? const Color(0xFFFF8C2E).withValues(alpha: 0.30)
        : const Color(0xFFC92A37).withValues(alpha: 0.24),
    textPrimary: isDark ? const Color(0xFFF7F1EE) : const Color(0xFF1A1214),
    textSecondary: isDark ? const Color(0xFFC2AFA9) : const Color(0xFF5C494C),
    textMuted: isDark ? const Color(0xFF8C7772) : const Color(0xFF7A6568),
    accentPrimary: isDark ? const Color(0xFFE63946) : const Color(0xFFC92A37),
    accentSecondary: isDark ? const Color(0xFFFF8C2E) : const Color(0xFFD96B16),
    semanticDanger: isDark ? const Color(0xFFFF4D6D) : const Color(0xFFB91C1C),
    semanticSuccess: isDark ? const Color(0xFF34D399) : const Color(0xFF047857),
    semanticWarning: isDark ? const Color(0xFFFFA94D) : const Color(0xFFD97706),
    sceneTop: isDark ? const Color(0xFF1A0F14) : const Color(0xFFFFF5F0),
    sceneMid: isDark ? const Color(0xFF110B0E) : const Color(0xFFFAF3EF),
    sceneBottom: isDark ? const Color(0xFF211214) : const Color(0xFFF6E6DF),
    sceneGlow: isDark ? const Color(0xFFE63946) : const Color(0xFFFF8C2E),
  );

  static EvaThemeTokens _rei({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.rei,
    isDark: isDark,
    displayTitle: 'EVA-00 绫波丽',
    codeBadge: 'UNIT-00',
    emptyGreeting: '指令已就绪，请告诉我你的需求',
    emptySubtitle: 'UNIT-00 AYANAMI · 静谧月光同步模式',
    canvasBg: isDark ? const Color(0xFF070C17) : const Color(0xFFF1F6FC),
    surface: isDark ? const Color(0xFF10192B) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF17243D) : const Color(0xFFE6EFFA),
    glassFill: isDark
        ? const Color(0xFF0F1A2E).withValues(alpha: 0.86)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.88),
    hairline: isDark
        ? Colors.white.withValues(alpha: 0.11)
        : const Color(0xFF0F172A).withValues(alpha: 0.14),
    rimStart: isDark
        ? const Color(0xFFBAE6FD).withValues(alpha: 0.24)
        : const Color(0xFF38BDF8).withValues(alpha: 0.28),
    textPrimary: isDark ? const Color(0xFFF1F5FB) : const Color(0xFF0F172A),
    textSecondary: isDark ? const Color(0xFF9AA9C0) : const Color(0xFF3B4D66),
    textMuted: isDark ? const Color(0xFF667996) : const Color(0xFF64748B),
    accentPrimary: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
    accentSecondary: isDark ? const Color(0xFF818CF8) : const Color(0xFF6366F1),
    semanticDanger: isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
    semanticSuccess: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
    semanticWarning: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
    sceneTop: isDark ? const Color(0xFF0B1426) : const Color(0xFFF4F9FF),
    sceneMid: isDark ? const Color(0xFF080E1B) : const Color(0xFFEDF4FC),
    sceneBottom: isDark ? const Color(0xFF101C33) : const Color(0xFFE2EEFA),
    sceneGlow: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0EA5E9),
  );

  static EvaThemeTokens _nerv({required bool isDark}) => EvaThemeTokens(
    character: EvaCharacter.nerv,
    isDark: isDark,
    displayTitle: 'NERV 综合指挥',
    codeBadge: 'MAGI · 03',
    emptyGreeting: 'MAGI 三联系统在线，等待指挥指令',
    emptySubtitle: 'MELCHIOR · BALTHASAR · CASPER 全模块就绪',
    canvasBg: isDark ? const Color(0xFF11151E) : const Color(0xFFECEFF4),
    surface: isDark ? const Color(0xFF1A202E) : const Color(0xFFFFFFFF),
    surfaceSoft: isDark ? const Color(0xFF232B3D) : const Color(0xFFE1E6F0),
    glassFill: isDark
        ? const Color(0xFF181E2B).withValues(alpha: 0.90)
        : const Color(0xFFF8FAFC).withValues(alpha: 0.92),
    hairline: isDark
        ? const Color(0xFFF0B43C).withValues(alpha: 0.16)
        : const Color(0xFF334155).withValues(alpha: 0.16),
    rimStart: isDark
        ? const Color(0xFFF0B43C).withValues(alpha: 0.28)
        : const Color(0xFF475569).withValues(alpha: 0.24),
    textPrimary: isDark ? const Color(0xFFEDF2F7) : const Color(0xFF111827),
    textSecondary: isDark ? const Color(0xFF9CA8BC) : const Color(0xFF475569),
    textMuted: isDark ? const Color(0xFF6E7B91) : const Color(0xFF64748B),
    accentPrimary: isDark ? const Color(0xFFF0B43C) : const Color(0xFFB45309),
    accentSecondary: isDark ? const Color(0xFF38D9A9) : const Color(0xFF0F766E),
    semanticDanger: isDark ? const Color(0xFFE5484D) : const Color(0xFFDC2626),
    semanticSuccess: isDark ? const Color(0xFF38D9A9) : const Color(0xFF059669),
    semanticWarning: isDark ? const Color(0xFFF0B43C) : const Color(0xFFB45309),
    sceneTop: isDark ? const Color(0xFF182030) : const Color(0xFFF4F6FA),
    sceneMid: isDark ? const Color(0xFF11151E) : const Color(0xFFECEFF4),
    sceneBottom: isDark ? const Color(0xFF1B1926) : const Color(0xFFE2E7F0),
    sceneGlow: isDark ? const Color(0xFFF0B43C) : const Color(0xFF0F766E),
  );
}
