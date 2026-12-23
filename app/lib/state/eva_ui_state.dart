import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Compile-time switch for the standalone EVA Agent build. Standard DSH builds
/// never read or expose any EVA UI state.
const bool evaUiBuild = String.fromEnvironment('DSH_EVA_BUILD') == '1';

enum EvaUiMode { eva, standard }

enum EvaCharacter { asuka, rei, nerv }

class EvaUiState {
  const EvaUiState({
    this.mode = EvaUiMode.eva,
    this.character = EvaCharacter.rei,
    this.showPortrait = true,
    this.showScene = true,
    this.enableMotion = true,
    this.customPortraitPath,
    this.loaded = false,
  });

  final EvaUiMode mode;
  final EvaCharacter character;
  final bool showPortrait;
  final bool showScene;
  final bool enableMotion;

  /// Optional locally imported anime portrait (e.g. from Xinghui / gallery).
  final String? customPortraitPath;
  final bool loaded;

  bool get isEva => evaUiBuild && mode == EvaUiMode.eva;
  bool get isStandard => !isEva;
  bool get effectiveShowPortrait => isEva && showPortrait;
  bool get effectiveShowScene => isEva && showScene;
  bool get effectiveEnableMotion => isEva && enableMotion;
  bool get hasCustomPortrait => customPortraitPath != null && customPortraitPath!.trim().isNotEmpty;

  EvaUiState copyWith({
    EvaUiMode? mode,
    EvaCharacter? character,
    bool? showPortrait,
    bool? showScene,
    bool? enableMotion,
    String? customPortraitPath,
    bool clearCustomPortrait = false,
    bool? loaded,
  }) => EvaUiState(
    mode: mode ?? this.mode,
    character: character ?? this.character,
    showPortrait: showPortrait ?? this.showPortrait,
    showScene: showScene ?? this.showScene,
    enableMotion: enableMotion ?? this.enableMotion,
    customPortraitPath: clearCustomPortrait ? null : (customPortraitPath ?? this.customPortraitPath),
    loaded: loaded ?? this.loaded,
  );
}

class EvaUiController extends Notifier<EvaUiState> {
  static const _modeKey = 'eva_ui.mode';
  static const _characterKey = 'eva_ui.character';
  static const _portraitKey = 'eva_ui.portrait';
  static const _sceneKey = 'eva_ui.scene';
  static const _motionKey = 'eva_ui.motion';
  static const _customPortraitKey = 'eva_ui.custom_portrait_path';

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
      final mode = prefs.getString(_modeKey) == EvaUiMode.standard.name ? EvaUiMode.standard : EvaUiMode.eva;
      final character = EvaCharacter.values.asNameMap()[prefs.getString(_characterKey)] ?? EvaCharacter.rei;
      final customPath = prefs.getString(_customPortraitKey)?.trim();
      state = EvaUiState(
        mode: mode,
        character: character,
        showPortrait: prefs.getBool(_portraitKey) ?? true,
        showScene: prefs.getBool(_sceneKey) ?? true,
        enableMotion: prefs.getBool(_motionKey) ?? true,
        customPortraitPath: customPath != null && customPath.isNotEmpty ? customPath : null,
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

  Future<void> setMode(EvaUiMode mode) =>
      _set((s) => s.copyWith(mode: mode), (p) => p.setString(_modeKey, mode.name));

  Future<void> setCharacter(EvaCharacter character) =>
      _set((s) => s.copyWith(character: character), (p) => p.setString(_characterKey, character.name));

  Future<void> setShowPortrait(bool value) =>
      _set((s) => s.copyWith(showPortrait: value), (p) => p.setBool(_portraitKey, value));

  Future<void> setShowScene(bool value) =>
      _set((s) => s.copyWith(showScene: value), (p) => p.setBool(_sceneKey, value));

  Future<void> setEnableMotion(bool value) =>
      _set((s) => s.copyWith(enableMotion: value), (p) => p.setBool(_motionKey, value));

  Future<void> setCustomPortraitPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return _set((s) => s.copyWith(clearCustomPortrait: true), (p) => p.remove(_customPortraitKey));
    }
    return _set((s) => s.copyWith(customPortraitPath: normalized), (p) => p.setString(_customPortraitKey, normalized));
  }
}

final evaUiProvider = NotifierProvider<EvaUiController, EvaUiState>(EvaUiController.new);
