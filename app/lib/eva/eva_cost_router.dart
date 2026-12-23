import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cost / capability tier used by both the model picker and the P2 cost-aware router.
enum EvaModelTier {
  free('免费', 0),
  lowCost('低价', 1),
  balanced('均衡', 2),
  flagship('旗舰', 3);

  const EvaModelTier(this.label, this.rank);

  final String label;
  final int rank;
}

/// Classifies a model's cost tier cleanly from its provider/id/name metadata.
EvaModelTier classifyModelTier(ModelInfo model) {
  final lower = '${model.provider} ${model.id} ${model.name}'.toLowerCase();
  if (lower.contains(':free') || lower.contains('free')) return EvaModelTier.free;
  if (lower.contains('flash') ||
      lower.contains('mini') ||
      lower.contains('lite') ||
      lower.contains('haiku') ||
      lower.contains('nano') ||
      lower.contains('small')) {
    return EvaModelTier.lowCost;
  }
  if (lower.contains('pro') ||
      lower.contains('opus') ||
      lower.contains('ultra') ||
      lower.contains('neon') ||
      lower.contains('astra') ||
      lower.contains('max') ||
      lower.contains('sonnet')) {
    return EvaModelTier.flagship;
  }
  return EvaModelTier.balanced;
}

/// Picks the best available T0 cheap/free model from [catalog] for housekeeping
/// tasks (title generation, summaries, context compaction), respecting an
/// optional user-pinned key (`provider\u0000modelId`).
ModelInfo? pickBestT0Model(ModelCatalog? catalog, {String? pinnedKey}) {
  if (catalog == null) return null;
  final all = <ModelInfo>[
    for (final g in catalog.groups) ...g.models,
  ];
  if (all.isEmpty) return null;
  if (pinnedKey != null && pinnedKey.isNotEmpty) {
    for (final m in all) {
      if ('${m.provider}\u0000${m.id}' == pinnedKey) return m;
    }
  }
  ModelInfo? best;
  var bestScore = 999;
  for (final m in all) {
    final tier = classifyModelTier(m);
    // Avoid routing housekeeping to Antigravity to preserve single-concurrency flagship quota.
    final isAgy = m.provider.toLowerCase().contains('agy') || m.provider.toLowerCase().contains('antigravity');
    final score = tier.rank * 10 + (isAgy ? 50 : 0);
    if (score < bestScore) {
      bestScore = score;
      best = m;
    }
  }
  return best;
}

class EvaCostRouterState {
  const EvaCostRouterState({
    this.enabled = true,
    this.autoCompactPrompt = true,
    this.compactThreshold = 0.72,
    this.pinnedT0Key,
    this.savedFlagshipCalls = 0,
    this.loaded = false,
  });

  final bool enabled;
  final bool autoCompactPrompt;

  /// Context utilization fraction (0.50..0.90) above which 1-tap smart compaction appears.
  final double compactThreshold;

  /// Optional user-selected T0 model (`provider\u0000modelId`).
  final String? pinnedT0Key;

  /// Real local counter of housekeeping / compaction actions offloaded from flagship quota.
  final int savedFlagshipCalls;
  final bool loaded;

  EvaCostRouterState copyWith({
    bool? enabled,
    bool? autoCompactPrompt,
    double? compactThreshold,
    String? pinnedT0Key,
    bool clearPinnedT0 = false,
    int? savedFlagshipCalls,
    bool? loaded,
  }) => EvaCostRouterState(
    enabled: enabled ?? this.enabled,
    autoCompactPrompt: autoCompactPrompt ?? this.autoCompactPrompt,
    compactThreshold: compactThreshold ?? this.compactThreshold,
    pinnedT0Key: clearPinnedT0 ? null : (pinnedT0Key ?? this.pinnedT0Key),
    savedFlagshipCalls: savedFlagshipCalls ?? this.savedFlagshipCalls,
    loaded: loaded ?? this.loaded,
  );
}

class EvaCostRouterController extends Notifier<EvaCostRouterState> {
  static const _enabledKey = 'eva_router.enabled';
  static const _autoCompactKey = 'eva_router.auto_compact';
  static const _thresholdKey = 'eva_router.threshold';
  static const _pinnedKey = 'eva_router.pinned_t0';
  static const _savedKey = 'eva_router.saved_calls';

  late Future<void> _loaded;

  @override
  EvaCostRouterState build() {
    _loaded = _load();
    return const EvaCostRouterState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pinned = prefs.getString(_pinnedKey)?.trim();
      state = EvaCostRouterState(
        enabled: prefs.getBool(_enabledKey) ?? true,
        autoCompactPrompt: prefs.getBool(_autoCompactKey) ?? true,
        compactThreshold: (prefs.getDouble(_thresholdKey) ?? 0.72).clamp(0.50, 0.90),
        pinnedT0Key: pinned != null && pinned.isNotEmpty ? pinned : null,
        savedFlagshipCalls: prefs.getInt(_savedKey) ?? 0,
        loaded: true,
      );
    } catch (_) {
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> _update(
    EvaCostRouterState Function(EvaCostRouterState s) transform,
    Future<void> Function(SharedPreferences p, EvaCostRouterState next) write,
  ) async {
    await _loaded;
    final next = transform(state).copyWith(loaded: true);
    state = next;
    try {
      await write(await SharedPreferences.getInstance(), next);
    } catch (_) {}
  }

  Future<void> setEnabled(bool v) =>
      _update((s) => s.copyWith(enabled: v), (p, n) => p.setBool(_enabledKey, n.enabled));

  Future<void> setAutoCompactPrompt(bool v) =>
      _update((s) => s.copyWith(autoCompactPrompt: v), (p, n) => p.setBool(_autoCompactKey, n.autoCompactPrompt));

  Future<void> setCompactThreshold(double v) => _update(
    (s) => s.copyWith(compactThreshold: v.clamp(0.50, 0.90)),
    (p, n) => p.setDouble(_thresholdKey, n.compactThreshold),
  );

  Future<void> setPinnedT0(ModelInfo? model) {
    if (model == null) {
      return _update((s) => s.copyWith(clearPinnedT0: true), (p, _) => p.remove(_pinnedKey));
    }
    final key = '${model.provider}\u0000${model.id}';
    return _update((s) => s.copyWith(pinnedT0Key: key), (p, _) => p.setString(_pinnedKey, key));
  }

  Future<void> recordSavedCall() => _update(
    (s) => s.copyWith(savedFlagshipCalls: s.savedFlagshipCalls + 1),
    (p, n) => p.setInt(_savedKey, n.savedFlagshipCalls),
  );
}

final evaCostRouterProvider = NotifierProvider<EvaCostRouterController, EvaCostRouterState>(EvaCostRouterController.new);
