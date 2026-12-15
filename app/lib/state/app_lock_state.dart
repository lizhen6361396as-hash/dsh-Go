import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 三号机功能里的应用锁（4 位 PIN）。只保存在本机 SharedPreferences 里。
class AppLockState {
  const AppLockState({
    this.loaded = false,
    this.enabled = false,
    this.pin = '1120',
    this.locked = false,
  });

  final bool loaded;
  final bool enabled;
  final String pin;
  final bool locked;

  AppLockState copyWith({bool? loaded, bool? enabled, String? pin, bool? locked}) => AppLockState(
    loaded: loaded ?? this.loaded,
    enabled: enabled ?? this.enabled,
    pin: pin ?? this.pin,
    locked: locked ?? this.locked,
  );
}

class AppLockController extends Notifier<AppLockState> {
  static const _enabledKey = 'erhaoji_lock_enabled';
  static const _pinKey = 'erhaoji_lock_pin';

  @override
  AppLockState build() {
    unawaited(_load());
    return const AppLockState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_enabledKey) ?? false;
    final pin = prefs.getString(_pinKey) ?? '1120';
    state = AppLockState(loaded: true, enabled: enabled, pin: pin, locked: enabled);
  }

  Future<void> _ready() async {
    if (!state.loaded) await _load();
  }

  Future<void> setEnabled(bool value) async {
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
    if (!ref.mounted) return;
    state = state.copyWith(enabled: value, locked: value ? state.locked : false);
  }

  /// 4 位数字；成功时返回 true。
  Future<bool> setPin(String pin) async {
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) return false;
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinKey, pin);
    if (ref.mounted) state = state.copyWith(pin: pin);
    return true;
  }

  void lockNow() {
    if (state.enabled) state = state.copyWith(locked: true);
  }

  bool unlock(String entered) {
    if (entered == state.pin) {
      state = state.copyWith(locked: false);
      return true;
    }
    return false;
  }
}

final appLockProvider = NotifierProvider<AppLockController, AppLockState>(AppLockController.new);
