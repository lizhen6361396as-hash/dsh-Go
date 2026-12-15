// 精简模式: the parts of the app beyond the chat that a person said they
// won't use, put away. First run asks once, right after 本机 or 远程主机
// (ui/onboarding/slim_step.dart); 设置 › 界面 › 精简模式 changes it after.
//
// Putting a part away takes away its ways in (the drawer, 模式, settings,
// tips, search) and stops what it keeps running; its data stays, so turning
// it back on brings it back as it was. Nothing is put away until the person
// says so: an upgrade changes nothing.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_mode_state.dart';

/// 贰号机精简版已从构建中移除的功能模块。
const _removedSlimFeatures = <SlimFeature>{
  SlimFeature.companion,
  SlimFeature.tavern,
  SlimFeature.whaleIsland,
};

/// What 精简模式 can put away, in the order it lists them.
enum SlimFeature {
  /// 伙伴小屋: her room, 她一直在, the porch and its neighbours.
  companion,

  /// 酒馆: character cards and stories.
  tavern,

  /// The pet in the chat (not the window over other apps, which 手机操控 and
  /// she share: it has its own switch).
  pets,

  /// 鲸屿's card at the top of 设置 (关于 keeps its own).
  whaleIsland,

  /// 社区: the forum and the groups.
  community;

  /// 当前构建中可供用户切换的功能项。
  static const selectable = <SlimFeature>[pets, community];
}

class SlimModeState {
  const SlimModeState({this.hidden = const {}, this.loaded = false});

  /// Put away. Empty: 精简模式 is off and everything shows.
  final Set<SlimFeature> hidden;
  final bool loaded;

  bool get on => hidden.any((f) => !_removedSlimFeatures.contains(f));

  bool shows(SlimFeature feature) => !_removedSlimFeatures.contains(feature) && !hidden.contains(feature);

  /// 贰号机精简版仅保留工作模式。
  bool showsMode(AppMode mode) => mode == AppMode.work;

  List<AppMode> get modes => const [AppMode.work];
}

class SlimModeController extends Notifier<SlimModeState> {
  static const key = 'slim_mode.hidden';

  late Future<void> _loaded;

  /// Done once the stored choice is read (or found unreadable).
  Future<void> get ready => _loaded;

  @override
  SlimModeState build() {
    _loaded = _load();
    return const SlimModeState();
  }

  Future<void> _load() async {
    var hidden = const <SlimFeature>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final names = SlimFeature.values.asNameMap();
      hidden = {for (final name in prefs.getStringList(key) ?? const <String>[]) ?names[name]};
    } catch (_) {
      // No preferences backend (tests) or an unreadable store: everything shows.
    }
    // A choice made while reading back wins over the stored value.
    if (ref.mounted && !state.loaded) state = SlimModeState(hidden: hidden, loaded: true);
  }

  /// Puts [hidden] away and brings back everything else.
  Future<void> set(Set<SlimFeature> hidden) async {
    final sanitized = hidden.difference(_removedSlimFeatures);
    state = SlimModeState(hidden: Set.unmodifiable(sanitized), loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, [
        for (final feature in SlimFeature.selectable)
          if (sanitized.contains(feature)) feature.name,
      ]);
    } catch (_) {}
  }

  /// [feature] shown or put away, the rest as they are.
  Future<void> show(SlimFeature feature, bool shown) =>
      set(shown ? state.hidden.difference({feature}) : {...state.hidden, feature});
}

final slimModeProvider = NotifierProvider<SlimModeController, SlimModeState>(SlimModeController.new);
