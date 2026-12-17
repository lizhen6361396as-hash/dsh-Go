import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 贰号机只作用于 Antigravity（acp:agy）会话的自动审批策略。
/// 风控守门设置（Clash 强拦截、并发上限）统一以本机桥接 ~/.dsh-go/antigravity-guard.json 为权威源。
class AntigravityPolicy {
  const AntigravityPolicy({
    this.loaded = false,
    this.autoApproveInAutoMode = true,
    this.globalAutoApprove = false,
  });

  final bool loaded;
  final bool autoApproveInAutoMode;
  final bool globalAutoApprove;

  AntigravityPolicy copyWith({
    bool? loaded,
    bool? autoApproveInAutoMode,
    bool? globalAutoApprove,
  }) => AntigravityPolicy(
    loaded: loaded ?? this.loaded,
    autoApproveInAutoMode: autoApproveInAutoMode ?? this.autoApproveInAutoMode,
    globalAutoApprove: globalAutoApprove ?? this.globalAutoApprove,
  );
}

class AntigravityPolicyController extends Notifier<AntigravityPolicy> {
  static const _autoModeKey = 'antigravity_auto_approve_in_auto_mode';
  static const _globalAutoKey = 'antigravity_global_auto_approve';

  @override
  AntigravityPolicy build() {
    unawaited(_load());
    return const AntigravityPolicy();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!ref.mounted) return;
    state = AntigravityPolicy(
      loaded: true,
      autoApproveInAutoMode: prefs.getBool(_autoModeKey) ?? true,
      globalAutoApprove: prefs.getBool(_globalAutoKey) ?? false,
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
}

final antigravityPolicyProvider = NotifierProvider<AntigravityPolicyController, AntigravityPolicy>(
  AntigravityPolicyController.new,
);
