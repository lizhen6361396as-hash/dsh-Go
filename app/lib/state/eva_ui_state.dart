import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../eva/eva_pack.dart';

export '../eva/eva_pack.dart'
    show EvaCharacter, EvaExpressionMood, EvaPackImportResult, EvaPackManifest, EvaPackRepository, InstalledEvaPack;

/// Compile-time switch for the standalone EVA Agent build. Standard DSH builds
/// never read or expose any EVA UI state.
const bool evaUiBuild = String.fromEnvironment('DSH_EVA_BUILD') == '1';

/// `eva`: Full NERV Command / Archive dual-mode UI with paired Light/Dark artwork.
/// `standard`: Compact wallpaper-free direct chat list mode with refined small typography.
enum EvaUiMode { eva, standard }

/// Built-in paired dual-state hero artwork presets (all 4 curated styles + free gallery upload).
/// - [gallery]: Default — Sunlit beach duo (White Archive) + vivid canon plugsuit on obsidian Cadillac OLED (Dark Cockpit).
/// - [silhouette]: Gold-sun silhouette on warm linen (White Archive) + vivid canon plugsuit on obsidian (Dark Cockpit).
/// - [classic]: Bright canon plugsuit on warm linen (White Archive) + vivid canon plugsuit on obsidian (Dark Cockpit).
/// - [beach]: Sunlit ocean beach duo (White Archive) + moonlit ocean beach duo (Dark Cockpit).
enum EvaBgPreset { gallery, silhouette, classic, beach }

/// Top-level shell destinations (strictly 2 visible tabs: `01 对话` & `02 指挥部`;
/// `capabilities` kept in enum only for backward compatibility with legacy callsites).
enum EvaShellTab { chat, hive, capabilities }

class EvaUiState {
  const EvaUiState({
    this.mode = EvaUiMode.eva,
    this.character = EvaCharacter.asuka,
    this.bgPreset = EvaBgPreset.gallery,
    this.showPortrait = true,
    this.showScene = true,
    this.enableMotion = true,
    this.focusReading = false,
    this.activeTab = EvaShellTab.chat,
    this.wallpaperOpacity = 0.80,
    this.bubbleOpacity = 0.88,
    this.showChatBg = true,
    this.chatBgPreset,
    this.customChatBgPath,
    this.chatBgOpacity = 0.78,
    this.chatBgBrightness = 1.0,
    this.chatBgBlur = 0.0,
    this.pinnedSessionIds = const {},
    this.customPortraitPath,
    this.customLightBgPath,
    this.customDarkBgPath,
    this.activePackId,
    this.installedPacks = const [],
    this.loaded = false,
  });

  final EvaUiMode mode;
  final EvaCharacter character;
  final EvaBgPreset bgPreset;
  final bool showPortrait;
  final bool showScene;
  final bool enableMotion;

  /// One-tap focus reading mode: temporarily hides scene wallpaper & motion for pure reading.
  final bool focusReading;

  /// Active tab in the 2-Tab NERV bottom dock (`chat` = 01 对话, `hive` = 02 指挥部).
  final EvaShellTab activeTab;

  /// Wallpaper visibility (0.25..1.0).
  final double wallpaperOpacity;

  /// AI bubble surface opacity (0.65..0.96), guaranteeing >= 65% floor for eye-care reading.
  final double bubbleOpacity;

  /// Independent 1v1 chat-room wallpaper toggle.
  final bool showChatBg;

  /// Optional chat-room wallpaper preset (`null` = follow Home preset, `'none'` = pure solid color,
  /// or `'beach_light'`, `'beach_dark'`, `'archive_light'`, `'command_dark'`, `'silhouette'`).
  final String? chatBgPreset;

  /// Optional custom gallery photo dedicated to the chat-room backdrop.
  final String? customChatBgPath;

  /// Chat-room wallpaper visibility (0.15..1.0), independent from Home screen.
  final double chatBgOpacity;

  /// Chat-room wallpaper brightness multiplier (0.30..1.40; 1.0 = original image).
  final double chatBgBrightness;

  /// Chat-room wallpaper Gaussian blur sigma (0.0..24.0; 0.0 = crisp original).
  final double chatBgBlur;

  /// Pinned 1v1 conversation keys (`dsh:<id>`, `agent:<backend>:<id>`).
  final Set<String> pinnedSessionIds;

  /// Optional custom avatar image path from device storage.
  final String? customPortraitPath;

  /// Optional custom Light-mode background image path.
  final String? customLightBgPath;

  /// Optional custom Dark-mode background image path.
  final String? customDarkBgPath;

  /// Optional active `.evapack` ID (null = built-in NERV 02x00 dual-mode theme).
  final String? activePackId;

  /// All installed `.evapack` archives discovered on disk.
  final List<InstalledEvaPack> installedPacks;
  final bool loaded;

  bool get isEva => evaUiBuild && mode == EvaUiMode.eva;
  bool get isStandard => !isEva;
  bool get effectiveShowPortrait => isEva && showPortrait;
  bool get effectiveShowScene => isEva && showScene;
  bool get effectiveEnableMotion => isEva && enableMotion;
  bool get hasCustomPortrait => customPortraitPath != null && customPortraitPath!.trim().isNotEmpty;
  bool get hasCustomLightBg => customLightBgPath != null && customLightBgPath!.trim().isNotEmpty;
  bool get hasCustomDarkBg => customDarkBgPath != null && customDarkBgPath!.trim().isNotEmpty;
  bool get hasCustomChatBg => customChatBgPath != null && customChatBgPath!.trim().isNotEmpty;
  bool get effectiveShowChatBg => isEva && showChatBg && chatBgPreset != 'none';

  String? customBgFor({required bool isDark}) => isDark ? customDarkBgPath : customLightBgPath;

  InstalledEvaPack? get activePack {
    final id = activePackId;
    if (id == null || id.isEmpty) return null;
    for (final pack in installedPacks) {
      if (pack.id == id) return pack;
    }
    return null;
  }

  EvaUiState copyWith({
    EvaUiMode? mode,
    EvaCharacter? character,
    EvaBgPreset? bgPreset,
    bool? showPortrait,
    bool? showScene,
    bool? enableMotion,
    bool? focusReading,
    EvaShellTab? activeTab,
    double? wallpaperOpacity,
    double? bubbleOpacity,
    bool? showChatBg,
    String? chatBgPreset,
    bool clearChatBgPreset = false,
    String? customChatBgPath,
    bool clearCustomChatBg = false,
    double? chatBgOpacity,
    double? chatBgBrightness,
    double? chatBgBlur,
    Set<String>? pinnedSessionIds,
    String? customPortraitPath,
    bool clearCustomPortrait = false,
    String? customLightBgPath,
    bool clearCustomLightBg = false,
    String? customDarkBgPath,
    bool clearCustomDarkBg = false,
    String? activePackId,
    bool clearActivePack = false,
    List<InstalledEvaPack>? installedPacks,
    bool? loaded,
  }) => EvaUiState(
    mode: mode ?? this.mode,
    character: character ?? this.character,
    bgPreset: bgPreset ?? this.bgPreset,
    showPortrait: showPortrait ?? this.showPortrait,
    showScene: showScene ?? this.showScene,
    enableMotion: enableMotion ?? this.enableMotion,
    focusReading: focusReading ?? this.focusReading,
    activeTab: activeTab ?? this.activeTab,
    wallpaperOpacity: (wallpaperOpacity ?? this.wallpaperOpacity).clamp(0.25, 1.0),
    bubbleOpacity: (bubbleOpacity ?? this.bubbleOpacity).clamp(0.65, 0.96),
    showChatBg: showChatBg ?? this.showChatBg,
    chatBgPreset: clearChatBgPreset ? null : (chatBgPreset ?? this.chatBgPreset),
    customChatBgPath: clearCustomChatBg ? null : (customChatBgPath ?? this.customChatBgPath),
    chatBgOpacity: (chatBgOpacity ?? this.chatBgOpacity).clamp(0.15, 1.0),
    chatBgBrightness: (chatBgBrightness ?? this.chatBgBrightness).clamp(0.30, 1.40),
    chatBgBlur: (chatBgBlur ?? this.chatBgBlur).clamp(0.0, 24.0),
    pinnedSessionIds: pinnedSessionIds ?? this.pinnedSessionIds,
    customPortraitPath: clearCustomPortrait ? null : (customPortraitPath ?? this.customPortraitPath),
    customLightBgPath: clearCustomLightBg ? null : (customLightBgPath ?? this.customLightBgPath),
    customDarkBgPath: clearCustomDarkBg ? null : (customDarkBgPath ?? this.customDarkBgPath),
    activePackId: clearActivePack ? null : (activePackId ?? this.activePackId),
    installedPacks: installedPacks ?? this.installedPacks,
    loaded: loaded ?? this.loaded,
  );
}

class EvaUiController extends Notifier<EvaUiState> {
  static const _modeKey = 'eva_ui.mode';
  static const _characterKey = 'eva_ui.character';
  static const _bgPresetKey = 'eva_ui.bg_preset';
  static const _portraitKey = 'eva_ui.portrait';
  static const _sceneKey = 'eva_ui.scene';
  static const _motionKey = 'eva_ui.motion';
  static const _wpOpacityKey = 'eva_ui.wallpaper_opacity';
  static const _bubbleOpacityKey = 'eva_ui.bubble_opacity';
  static const _showChatBgKey = 'eva_ui.show_chat_bg';
  static const _chatBgPresetKey = 'eva_ui.chat_bg_preset';
  static const _customChatBgKey = 'eva_ui.custom_chat_bg_path';
  static const _chatBgOpacityKey = 'eva_ui.chat_bg_opacity';
  static const _chatBgBrightnessKey = 'eva_ui.chat_bg_brightness';
  static const _chatBgBlurKey = 'eva_ui.chat_bg_blur';
  static const _pinnedKey = 'eva_ui.pinned_keys';
  static const _customPortraitKey = 'eva_ui.custom_portrait_path';
  static const _customLightBgKey = 'eva_ui.custom_light_bg_path';
  static const _customDarkBgKey = 'eva_ui.custom_dark_bg_path';
  static const _activePackKey = 'eva_ui.active_pack_id';

  late Future<void> _loaded;

  @override
  EvaUiState build() {
    if (!evaUiBuild) return const EvaUiState(mode: EvaUiMode.standard, loaded: true);
    _loaded = _load();
    return const EvaUiState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final packs = await EvaPackRepository.listInstalled();
      final mode = prefs.getString(_modeKey) == EvaUiMode.standard.name ? EvaUiMode.standard : EvaUiMode.eva;
      final character = EvaCharacter.values.asNameMap()[prefs.getString(_characterKey)] ?? EvaCharacter.asuka;
      final bgPreset = EvaBgPreset.values.asNameMap()[prefs.getString(_bgPresetKey)] ?? EvaBgPreset.gallery;
      final customPath = prefs.getString(_customPortraitKey)?.trim();
      final customLight = prefs.getString(_customLightBgKey)?.trim();
      final customDark = prefs.getString(_customDarkBgKey)?.trim();
      final savedPackId = prefs.getString(_activePackKey)?.trim();
      final validPackId = savedPackId != null && packs.any((p) => p.id == savedPackId) ? savedPackId : null;
      final wpOpacity = (prefs.getDouble(_wpOpacityKey) ?? 0.80).clamp(0.25, 1.0);
      final bubbleOpacity = (prefs.getDouble(_bubbleOpacityKey) ?? 0.88).clamp(0.65, 0.96);
      final showChatBg = prefs.getBool(_showChatBgKey) ?? true;
      final chatBgPreset = prefs.getString(_chatBgPresetKey)?.trim();
      final customChatBg = prefs.getString(_customChatBgKey)?.trim();
      final chatBgOpacity = (prefs.getDouble(_chatBgOpacityKey) ?? 0.78).clamp(0.15, 1.0);
      final chatBgBrightness = (prefs.getDouble(_chatBgBrightnessKey) ?? 1.0).clamp(0.30, 1.40);
      final chatBgBlur = (prefs.getDouble(_chatBgBlurKey) ?? 0.0).clamp(0.0, 24.0);
      final pinned = (prefs.getStringList(_pinnedKey) ?? const <String>[]).toSet();
      state = EvaUiState(
        mode: mode,
        character: character,
        bgPreset: bgPreset,
        showPortrait: prefs.getBool(_portraitKey) ?? true,
        showScene: prefs.getBool(_sceneKey) ?? true,
        enableMotion: prefs.getBool(_motionKey) ?? true,
        focusReading: false,
        activeTab: state.activeTab == EvaShellTab.capabilities ? EvaShellTab.chat : state.activeTab,
        wallpaperOpacity: wpOpacity,
        bubbleOpacity: bubbleOpacity,
        showChatBg: showChatBg,
        chatBgPreset: chatBgPreset != null && chatBgPreset.isNotEmpty ? chatBgPreset : null,
        customChatBgPath: customChatBg != null && customChatBg.isNotEmpty ? customChatBg : null,
        chatBgOpacity: chatBgOpacity,
        chatBgBrightness: chatBgBrightness,
        chatBgBlur: chatBgBlur,
        pinnedSessionIds: pinned,
        customPortraitPath: customPath != null && customPath.isNotEmpty ? customPath : null,
        customLightBgPath: customLight != null && customLight.isNotEmpty ? customLight : null,
        customDarkBgPath: customDark != null && customDark.isNotEmpty ? customDark : null,
        activePackId: validPackId,
        installedPacks: packs,
        loaded: true,
      );
    } catch (_) {
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> _set(
    EvaUiState Function(EvaUiState current) transform,
    Future<void> Function(SharedPreferences prefs) write,
  ) async {
    if (!evaUiBuild) return;
    await _loaded;
    final next = transform(state).copyWith(loaded: true);
    state = next;
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // Kept for this run when preferences are unavailable (tests).
    }
  }

  Future<void> setMode(EvaUiMode mode) => _set(
    (s) => s.copyWith(mode: mode),
    (p) => p.setString(_modeKey, mode.name),
  );

  Future<void> setBgPreset(EvaBgPreset preset) => _set(
    (s) => s.copyWith(bgPreset: preset, clearCustomLightBg: true, clearCustomDarkBg: true),
    (p) async {
      await p.setString(_bgPresetKey, preset.name);
      await p.remove(_customLightBgKey);
      await p.remove(_customDarkBgKey);
    },
  );

  Future<void> setWallpaperOpacity(double value) {
    final v = value.clamp(0.25, 1.0);
    return _set((s) => s.copyWith(wallpaperOpacity: v), (p) => p.setDouble(_wpOpacityKey, v));
  }

  Future<void> setBubbleOpacity(double value) {
    final v = value.clamp(0.65, 0.96);
    return _set((s) => s.copyWith(bubbleOpacity: v), (p) => p.setDouble(_bubbleOpacityKey, v));
  }

  Future<void> setShowChatBg(bool value) =>
      _set((s) => s.copyWith(showChatBg: value), (p) => p.setBool(_showChatBgKey, value));

  Future<void> setChatBgOpacity(double value) {
    final v = value.clamp(0.15, 1.0);
    return _set((s) => s.copyWith(chatBgOpacity: v), (p) => p.setDouble(_chatBgOpacityKey, v));
  }

  Future<void> setChatBgBrightness(double value) {
    final v = value.clamp(0.30, 1.40);
    return _set((s) => s.copyWith(chatBgBrightness: v), (p) => p.setDouble(_chatBgBrightnessKey, v));
  }

  Future<void> setChatBgBlur(double value) {
    final v = value.clamp(0.0, 24.0);
    return _set((s) => s.copyWith(chatBgBlur: v), (p) => p.setDouble(_chatBgBlurKey, v));
  }

  Future<void> resetChatBgAdjustments() => _set(
    (s) => s.copyWith(chatBgOpacity: 0.78, chatBgBrightness: 1.0, chatBgBlur: 0.0, bubbleOpacity: 0.90),
    (p) async {
      await p.setDouble(_chatBgOpacityKey, 0.78);
      await p.setDouble(_chatBgBrightnessKey, 1.0);
      await p.setDouble(_chatBgBlurKey, 0.0);
      await p.setDouble(_bubbleOpacityKey, 0.90);
    },
  );

  Future<void> setChatBgPreset(String? preset) {
    final normalized = preset?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set(
        (s) => s.copyWith(clearChatBgPreset: true, clearCustomChatBg: true, showChatBg: true),
        (p) async {
          await p.remove(_chatBgPresetKey);
          await p.remove(_customChatBgKey);
          await p.setBool(_showChatBgKey, true);
        },
      );
    }
    return _set(
      (s) => s.copyWith(chatBgPreset: normalized, clearCustomChatBg: true, showChatBg: normalized != 'none'),
      (p) async {
        await p.setString(_chatBgPresetKey, normalized);
        await p.remove(_customChatBgKey);
        await p.setBool(_showChatBgKey, normalized != 'none');
      },
    );
  }

  Future<void> setCustomChatBgPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomChatBg: true), (p) => p.remove(_customChatBgKey));
    }
    return _set(
      (s) => s.copyWith(customChatBgPath: normalized, clearChatBgPreset: true, showChatBg: true),
      (p) async {
        await p.setString(_customChatBgKey, normalized);
        await p.remove(_chatBgPresetKey);
        await p.setBool(_showChatBgKey, true);
      },
    );
  }

  Future<void> togglePin(String key) => _set(
    (s) {
      final next = Set<String>.from(s.pinnedSessionIds);
      if (!next.add(key)) next.remove(key);
      return s.copyWith(pinnedSessionIds: next);
    },
    (p) {
      final next = Set<String>.from(state.pinnedSessionIds);
      return p.setStringList(_pinnedKey, next.toList());
    },
  );

  Future<void> setCharacter(EvaCharacter character) => _set(
    (s) => s.copyWith(character: character, clearActivePack: true),
    (p) async {
      await p.setString(_characterKey, character.name);
      await p.remove(_activePackKey);
    },
  );

  Future<void> setShowPortrait(bool value) =>
      _set((s) => s.copyWith(showPortrait: value), (p) => p.setBool(_portraitKey, value));

  Future<void> setShowScene(bool value) =>
      _set((s) => s.copyWith(showScene: value), (p) => p.setBool(_sceneKey, value));

  Future<void> setEnableMotion(bool value) =>
      _set((s) => s.copyWith(enableMotion: value), (p) => p.setBool(_motionKey, value));

  /// Ephemeral one-tap focus reading switch (does not overwrite saved theme prefs).
  void toggleFocusReading() {
    if (!evaUiBuild || !state.isEva) return;
    state = state.copyWith(focusReading: !state.focusReading);
  }

  void setFocusReading(bool value) {
    if (!evaUiBuild || state.focusReading == value) return;
    state = state.copyWith(focusReading: value);
  }

  void setActiveTab(EvaShellTab tab) {
    final normalized = tab == EvaShellTab.capabilities ? EvaShellTab.chat : tab;
    if (!evaUiBuild || state.activeTab == normalized) return;
    state = state.copyWith(activeTab: normalized);
  }

  Future<void> setCustomPortraitPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomPortrait: true), (p) => p.remove(_customPortraitKey));
    }
    return _set(
      (s) => s.copyWith(customPortraitPath: normalized),
      (p) => p.setString(_customPortraitKey, normalized),
    );
  }

  Future<void> setCustomLightBgPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomLightBg: true), (p) => p.remove(_customLightBgKey));
    }
    return _set(
      (s) => s.copyWith(customLightBgPath: normalized),
      (p) => p.setString(_customLightBgKey, normalized),
    );
  }

  Future<void> setCustomDarkBgPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomDarkBg: true), (p) => p.remove(_customDarkBgKey));
    }
    return _set(
      (s) => s.copyWith(customDarkBgPath: normalized),
      (p) => p.setString(_customDarkBgKey, normalized),
    );
  }

  Future<void> setActivePack(String? packId) {
    final normalized = packId?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearActivePack: true), (p) => p.remove(_activePackKey));
    }
    return _set((s) {
      final pack = s.installedPacks.where((p) => p.id == normalized).firstOrNull;
      return s.copyWith(
        activePackId: pack?.id,
        character: pack?.manifest.character ?? s.character,
      );
    }, (p) => p.setString(_activePackKey, normalized));
  }

  Future<EvaPackImportResult> importEvaPack() async {
    if (!evaUiBuild) return const EvaPackImportResult(error: '当前版本未启用 EVA 主题包');
    await _loaded;
    final res = await EvaPackRepository.pickAndImport();
    if (!res.ok || res.pack == null) return res;
    final packs = await EvaPackRepository.listInstalled();
    final pack = res.pack!;
    await _set(
      (s) => s.copyWith(
        installedPacks: packs,
        activePackId: pack.id,
        character: pack.manifest.character,
        mode: EvaUiMode.eva,
      ),
      (p) async {
        await p.setString(_activePackKey, pack.id);
        await p.setString(_characterKey, pack.manifest.character.name);
        await p.setString(_modeKey, EvaUiMode.eva.name);
      },
    );
    return res;
  }

  Future<void> removeEvaPack(String id) async {
    if (!evaUiBuild) return;
    await _loaded;
    await EvaPackRepository.removePack(id);
    final packs = await EvaPackRepository.listInstalled();
    final wasActive = state.activePackId == id;
    await _set(
      (s) => s.copyWith(installedPacks: packs, clearActivePack: wasActive),
      (p) async {
        if (wasActive) await p.remove(_activePackKey);
      },
    );
  }
}

final evaUiProvider = NotifierProvider<EvaUiController, EvaUiState>(EvaUiController.new);
