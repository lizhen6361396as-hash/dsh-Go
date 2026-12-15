import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 本地管理 Antigravity 会话的归档/隐藏状态。归档后从历史列表隐藏，可恢复；
/// 彻底删除会在本机 DSH Go 永久隐藏（不会操作 agy 自己保存的会话文件）。
class AgentArchiveState {
  const AgentArchiveState({
    this.loaded = false,
    this.archived = const <String>{},
    this.deleted = const <String>{},
  });

  final bool loaded;
  final Set<String> archived;
  final Set<String> deleted;

  bool isHidden(String id) => archived.contains(id) || deleted.contains(id);

  AgentArchiveState copyWith({bool? loaded, Set<String>? archived, Set<String>? deleted}) => AgentArchiveState(
    loaded: loaded ?? this.loaded,
    archived: archived ?? this.archived,
    deleted: deleted ?? this.deleted,
  );
}

class AgentArchiveController extends Notifier<AgentArchiveState> {
  static const _key = 'antigravity_archive_v1';

  @override
  AgentArchiveState build() {
    unawaited(_load());
    return const AgentArchiveState();
  }

  Future<void> _load() async {
    if (state.loaded) return;
    Set<String> archived = <String>{};
    Set<String> deleted = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final map = jsonDecode(raw);
        if (map is Map) {
          archived = {...(map['archived'] is List ? (map['archived'] as List).map((e) => e.toString()) : const <String>[])};
          deleted = {...(map['deleted'] is List ? (map['deleted'] as List).map((e) => e.toString()) : const <String>[])};
        }
      }
    } catch (_) {}
    if (ref.mounted) state = AgentArchiveState(loaded: true, archived: archived, deleted: deleted);
  }

  Future<void> _save(AgentArchiveState next) async {
    state = next.copyWith(loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({'archived': next.archived.toList(), 'deleted': next.deleted.toList()}),
      );
    } catch (_) {}
  }

  Future<void> archive(String id) async {
    if (!state.loaded) await _load();
    final next = Set<String>.from(state.archived)..add(id);
    await _save(state.copyWith(archived: next));
  }

  Future<void> restore(String id) async {
    if (!state.loaded) await _load();
    final next = Set<String>.from(state.archived)..remove(id);
    await _save(state.copyWith(archived: next));
  }

  Future<void> deleteForever(String id) async {
    if (!state.loaded) await _load();
    final archived = Set<String>.from(state.archived)..remove(id);
    final deleted = Set<String>.from(state.deleted)..add(id);
    await _save(state.copyWith(archived: archived, deleted: deleted));
  }
}

final agentArchiveProvider = NotifierProvider<AgentArchiveController, AgentArchiveState>(AgentArchiveController.new);
