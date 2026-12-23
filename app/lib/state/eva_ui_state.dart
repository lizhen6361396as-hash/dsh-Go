import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../eva/eva_pack.dart';

export '../eva/eva_pack.dart' show EvaCharacter, EvaExpressionMood, EvaPackImportResult, EvaPackManifest, EvaPackRepository, InstalledEvaPack;

/// Compile-time switch for the standalone EVA Agent build. Standard DSH builds
/// never read or expose any EVA UI state.
const bool evaUiBuild = String.fromEnvironment('DSH_EVA_BUILD') == '1';

enum EvaUiMode { eva, standard }

/// Top-level 3-Tab shell destinations active in EVA mode (Chat / Hive / Capabilities).
enum EvaShellTab { chat, hive, capabilities }

class EvaUiState {
  const EvaUiState({
    this.mode = EvaUiMode.eva,
    this.character = EvaCharacter.asuka,
    this.showPortrait = true,
    this.showScene = true,
    this.enableMotion = true,
    this.focusReading = false,
    this.activeTab = EvaShellTab.chat,
    this.wallpaperOpacity = 0.78,
    this.bubbleOpacity = 0.86,
    this.pinnedSessionIds = const {},
    this.customPortraitPath,
    this.activePackId,
    this.installedPacks = const [],
    this.loaded = false,
  });

  final EvaUiMode mode;
  final EvaCharacter character;
  final bool showPortrait;
  final bool showScene;
  final bool enableMotion;

  /// One-tap focus reading mode: temporarily hides scene wallpaper & motion for pure long-form reading.
  final bool focusReading;

  /// Active tab in the 3-Tab EVA liquid-glass navigation shell.
  final EvaShellTab activeTab;

  /// Wallpaper visibility (0.25..1.0), adapted from Unit-03 liquid-glass controls.
  final double wallpaperOpacity;

  /// AI bubble surface opacity (0.65..0.96), guaranteeing >= 65% floor for eye-care reading.
  final double bubbleOpacity;

  /// Pinned conversation keys (`dsh:<id>`, `room:<id>`, `agent:<backend>`) in the QQ9 inbox home.
  final Set<String> pinnedSessionIds;

  /// Optional single-image local portrait override from gallery.
  final String? customPortraitPath;

  /// Optional active `.evapack` ID (null = built-in mature Rebuild themes).
  final String? activePackId;

  /// All installed `.evapack` archives discovered on disk.
  final List<InstalledEvaPack> installedPacks;
  final bool loaded;

  bool get isEva => evaUiBuild && mode == EvaUiMode.eva;
  bool get isStandard => !isEva;
  bool get effectiveShowPortrait => isEva && showPortrait && !focusReading;
  bool get effectiveShowScene => isEva && showScene && !focusReading;
  bool get effectiveEnableMotion => isEva && enableMotion && !focusReading;
  bool get hasCustomPortrait => customPortraitPath != null && customPortraitPath!.trim().isNotEmpty;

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
    bool? showPortrait,
    bool? showScene,
    bool? enableMotion,
    bool? focusReading,
    EvaShellTab? activeTab,
    double? wallpaperOpacity,
    double? bubbleOpacity,
    Set<String>? pinnedSessionIds,
    String? customPortraitPath,
    bool clearCustomPortrait = false,
    String? activePackId,
    bool clearActivePack = false,
    List<InstalledEvaPack>? installedPacks,
    bool? loaded,
  }) => EvaUiState(
    mode: mode ?? this.mode,
    character: character ?? this.character,
    showPortrait: showPortrait ?? this.showPortrait,
    showScene: showScene ?? this.showScene,
    enableMotion: enableMotion ?? this.enableMotion,
    focusReading: focusReading ?? this.focusReading,
    activeTab: activeTab ?? this.activeTab,
    wallpaperOpacity: (wallpaperOpacity ?? this.wallpaperOpacity).clamp(0.25, 1.0),
    bubbleOpacity: (bubbleOpacity ?? this.bubbleOpacity).clamp(0.65, 0.96),
    pinnedSessionIds: pinnedSessionIds ?? this.pinnedSessionIds,
    customPortraitPath: clearCustomPortrait ? null : (customPortraitPath ?? this.customPortraitPath),
    activePackId: clearActivePack ? null : (activePackId ?? this.activePackId),
    installedPacks: installedPacks ?? this.installedPacks,
    loaded: loaded ?? this.loaded,
  );
}

class EvaUiController extends Notifier<EvaUiState> {
  static const _modeKey = 'eva_ui.mode';
  static const _characterKey = 'eva_ui.character';
  static const _portraitKey = 'eva_ui.portrait';
  static const _sceneKey = 'eva_ui.scene';
  static const _motionKey = 'eva_ui.motion';
  static const _wpOpacityKey = 'eva_ui.wallpaper_opacity';
  static const _bubbleOpacityKey = 'eva_ui.bubble_opacity';
  static const _pinnedKey = 'eva_ui.pinned_keys';
  static const _customPortraitKey = 'eva_ui.custom_portrait_path';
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
      final customPath = prefs.getString(_customPortraitKey)?.trim();
      final savedPackId = prefs.getString(_activePackKey)?.trim();
      final validPackId = savedPackId != null && packs.any((p) => p.id == savedPackId) ? savedPackId : null;
      final wpOpacity = (prefs.getDouble(_wpOpacityKey) ?? 0.78).clamp(0.25, 1.0);
      final bubbleOpacity = (prefs.getDouble(_bubbleOpacityKey) ?? 0.86).clamp(0.65, 0.96);
      final pinned = (prefs.getStringList(_pinnedKey) ?? const <String>[]).toSet();
      state = EvaUiState(
        mode: mode,
        character: character,
        showPortrait: prefs.getBool(_portraitKey) ?? true,
        showScene: prefs.getBool(_sceneKey) ?? true,
        enableMotion: prefs.getBool(_motionKey) ?? true,
        focusReading: state.focusReading,
        activeTab: state.activeTab,
        wallpaperOpacity: wpOpacity,
        bubbleOpacity: bubbleOpacity,
        pinnedSessionIds: pinned,
        customPortraitPath: customPath != null && customPath.isNotEmpty ? customPath : null,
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

  Future<void> setWallpaperOpacity(double value) {
    final v = value.clamp(0.25, 1.0);
    return _set((s) => s.copyWith(wallpaperOpacity: v), (p) => p.setDouble(_wpOpacityKey, v));
  }

  Future<void> setBubbleOpacity(double value) {
    final v = value.clamp(0.65, 0.96);
    return _set((s) => s.copyWith(bubbleOpacity: v), (p) => p.setDouble(_bubbleOpacityKey, v));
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

  /// Ephemeral one-tap focus reading switch (does not overwrite user's saved theme prefs).
  void toggleFocusReading() {
    if (!evaUiBuild || !state.isEva) return;
    state = state.copyWith(focusReading: !state.focusReading);
  }

  void setFocusReading(bool value) {
    if (!evaUiBuild || state.focusReading == value) return;
    state = state.copyWith(focusReading: value);
  }

  void setActiveTab(EvaShellTab tab) {
    if (!evaUiBuild || state.activeTab == tab) return;
    state = state.copyWith(activeTab: tab);
  }

  Future<void> setCustomPortraitPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomPortrait: true), (p) => p.remove(_customPortraitKey));
    }
    return _set((s) => s.copyWith(customPortraitPath: normalized), (p) => p.setString(_customPortraitKey, normalized));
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
