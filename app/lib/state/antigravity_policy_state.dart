import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 三号机带过来的、只作用于 Antigravity（acp:agy）会话的策略。
class AntigravityPolicy {
  const AntigravityPolicy({
    this.loaded = false,
    this.autoApproveInAutoMode = false,
    this.globalAutoApprove = false,
    this.strictNetworkGuard = true,
    this.maxConcurrent = 2,
  });

  final bool loaded;
  final bool autoApproveInAutoMode;
  final bool globalAutoApprove;
  final bool strictNetworkGuard;
  final int maxConcurrent;

  AntigravityPolicy copyWith({
    bool? loaded,
    bool? autoApproveInAutoMode,
    bool? globalAutoApprove,
    bool? strictNetworkGuard,
    int? maxConcurrent,
  }) => AntigravityPolicy(
    loaded: loaded ?? this.loaded,
    autoApproveInAutoMode: autoApproveInAutoMode ?? this.autoApproveInAutoMode,
    globalAutoApprove: globalAutoApprove ?? this.globalAutoApprove,
    strictNetworkGuard: strictNetworkGuard ?? this.strictNetworkGuard,
    maxConcurrent: maxConcurrent ?? this.maxConcurrent,
  );
}

class AntigravityPolicyController extends Notifier<AntigravityPolicy> {
  static const _autoModeKey = 'antigravity_auto_approve_in_auto_mode';
  static const _globalAutoKey = 'antigravity_global_auto_approve';
  static const _guardKey = 'antigravity_strict_network_guard';
  static const _maxConcurrentKey = 'antigravity_max_concurrent';

  @override
  AntigravityPolicy build() {
    unawaited(_load());
    return const AntigravityPolicy();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = AntigravityPolicy(
      loaded: true,
      autoApproveInAutoMode: prefs.getBool(_autoModeKey) ?? false,
      globalAutoApprove: prefs.getBool(_globalAutoKey) ?? false,
      strictNetworkGuard: prefs.getBool(_guardKey) ?? true,
      maxConcurrent: (prefs.getInt(_maxConcurrentKey) ?? 2).clamp(1, 8),
    );
  }

  Future<void> _ready() async {
    if (!state.loaded) await _load();
  }

  Future<void> setAutoApproveInAutoMode(bool value) async {
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoModeKey, value);
    if (ref.mounted) state = state.copyWith(autoApproveInAutoMode: value);
  }

  Future<void> setGlobalAutoApprove(bool value) async {
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_globalAutoKey, value);
    if (ref.mounted) state = state.copyWith(globalAutoApprove: value);
  }

  Future<void> setStrictNetworkGuard(bool value) async {
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_guardKey, value);
    if (ref.mounted) state = state.copyWith(strictNetworkGuard: value);
  }

  Future<void> setMaxConcurrent(int value) async {
    if (value < 1 || value > 8) return;
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_maxConcurrentKey, value);
    if (ref.mounted) state = state.copyWith(maxConcurrent: value);
  }
}

final antigravityPolicyProvider = NotifierProvider<AntigravityPolicyController, AntigravityPolicy>(
  AntigravityPolicyController.new,
);
