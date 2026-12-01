// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): Pi's conversations, kept on this device.
//
// Why the app keeps them and not Pi
// ---------------------------------
// This build runs Pi as `pi --mode rpc --no-session` (`PiProcess.kt`), and Pi
// 1.7.0's own words are that an ephemeral session "cannot be resumed after Pi
// exits" (`docs/sessions.md`). Its session RPC surface reflects that:
// `switch_session` takes a session *file* path and `new_session`/`fork`/`clone`
// only ever talk about the live session — with `--no-session` there is no file
// to switch to. So a resume that Pi could honour does not exist here, and
// pretending otherwise would be a lie in the UI.
//
// What is real: the transcript the app itself rendered. This store keeps it,
// bounded, in SharedPreferences, keyed by conversation, and the chat page
// shows it again after a restart. Pi's own context starts fresh on every
// start — the resumed rows are history the person can read, not context Pi
// remembers, and the controller says so in a notice.
//
// Keys: one master, one conversation
// ----------------------------------
// Every record is keyed by `(master, sessionId)`:
//
//   * `master` is who owns the conversation. `PiMaster.local` is this app's own
//     Pi 模式. A cooperative/paired session (an agent team sharing one Pi, a
//     second window, a future second engine) uses its own master string, so its
//     conversations can never collide with, overwrite or be listed as the
//     local ones — isolation by construction, not by a naming convention.
//   * `sessionId` is the app's own id for one conversation (`pi-<millis>-<n>`),
//     never a DSH session id and never Pi's ephemeral `sessionId` (that one is
//     kept beside it as `piSessionId`, for diagnostics only).
//
// The DSH side is untouched: this file imports no DSH state, and the DSH
// selection/draft stores never see these keys.
//
// Pure Dart (only `shared_preferences` for the default backend) so the whole
// encode → write → read → decode path runs in a plain `dart test`.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../pi_core/chat/chat_models.dart';

/// Which owner a conversation belongs to.
abstract final class PiMaster {
  /// This app's own Pi 模式.
  static const String local = 'local';
}

/// One Pi conversation's identity: whose it is, and which one.
class PiConversationKey {
  const PiConversationKey(this.master, this.sessionId);

  final String master;
  final String sessionId;

  /// `master/sessionId`, with both halves escaped so a master containing `/`
  /// can never address another master's record.
  String encode() => '${_escape(master)}/${_escape(sessionId)}';

  static PiConversationKey? parse(String raw) {
    final int slash = raw.indexOf('/');
    if (slash <= 0 || slash == raw.length - 1) return null;
    final String master = _unescape(raw.substring(0, slash));
    final String sessionId = _unescape(raw.substring(slash + 1));
    if (master.isEmpty || sessionId.isEmpty) return null;
    return PiConversationKey(master, sessionId);
  }

  static String _escape(String value) => value.replaceAll('%', '%25').replaceAll('/', '%2F');

  static String _unescape(String value) => value.replaceAll('%2F', '/').replaceAll('%25', '%');

  @override
  bool operator ==(Object other) =>
      other is PiConversationKey && other.master == master && other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(master, sessionId);

  @override
  String toString() => encode();
}

/// One kept conversation: its rows, when it was last touched, and which Pi
/// session answered in it (diagnostics only — that id is ephemeral).
class PiConversationRecord {
  const PiConversationRecord({
    required this.key,
    required this.updatedAt,
    this.createdAt,
    this.piSessionId,
    this.items = const <ChatItem>[],
    this.truncated = false,
  });

  final PiConversationKey key;
  final DateTime updatedAt;
  final DateTime? createdAt;
  final String? piSessionId;
  final List<ChatItem> items;

  /// Some rows were dropped or cut to stay inside the store's bounds.
  final bool truncated;

  String get master => key.master;
  String get sessionId => key.sessionId;

  bool get isEmpty => items.isEmpty;

  /// The first thing the person asked, for a picker row; null when nothing was.
  String? get title {
    for (final ChatItem item in items) {
      if (item is UserMessageItem) {
        final String text = item.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (text.isEmpty) continue;
        return text.length <= 40 ? text : '${text.substring(0, 40)}…';
      }
    }
    return null;
  }

  PiConversationRecord copyWith({
    List<ChatItem>? items,
    DateTime? updatedAt,
    DateTime? createdAt,
    String? piSessionId,
    bool? truncated,
  }) => PiConversationRecord(
    key: key,
    updatedAt: updatedAt ?? this.updatedAt,
    createdAt: createdAt ?? this.createdAt,
    piSessionId: piSessionId ?? this.piSessionId,
    items: items ?? this.items,
    truncated: truncated ?? this.truncated,
  );
}

/// Where the store's one JSON document lives. Injected so tests (and a future
/// per-master file layout) do not need the platform preferences.
abstract class PiConversationBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

/// The app's backend: one SharedPreferences string.
class PiPrefsBackend implements PiConversationBackend {
  const PiPrefsBackend();

  @override
  Future<String?> read(String key) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // No preferences backend (tests) or a full disk: the conversation stays
      // in memory for this run, and the next save tries again.
    }
  }

  @override
  Future<void> remove(String key) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(key);
    } catch (_) {}
  }
}

/// Bounded, versioned, per-(master, conversation) store of Pi transcripts.
///
/// Read it after [restore]; writes are synchronous against the in-memory map
/// and reach the backend through [flush] (the controller debounces it).
class PiConversationStore {
  PiConversationStore({
    PiConversationBackend backend = const PiPrefsBackend(),
    this.maxConversations = 12,
    this.maxItems = 120,
    this.maxTextChars = 6000,
    this.maxToolOutputChars = 2000,
    this.maxBytes = 1500000,
  }) : _backend = backend;

  /// Where the document lives. Bumping this key (or [version]) drops old data
  /// instead of mis-reading it.
  static const String preferenceKey = 'pi_conversations_v1';

  /// Payload version. An unknown version is ignored, never guessed at.
  static const int version = 1;

  final PiConversationBackend _backend;

  /// Newest N conversations survive (all masters together, oldest dropped).
  final int maxConversations;

  /// Rows kept per conversation: the newest N, older ones dropped.
  final int maxItems;

  /// Caps so one long answer cannot fill the preferences file.
  final int maxTextChars;
  final int maxToolOutputChars;

  /// Hard ceiling for the encoded document. Preferences are one XML value on
  /// Android; a few MB there would be read and parsed at every launch, so the
  /// oldest conversations are dropped until the document fits.
  final int maxBytes;

  final Map<String, PiConversationRecord> _records = <String, PiConversationRecord>{};

  /// master -> conversation id shown last, for that master.
  final Map<String, String> _selected = <String, String>{};

  bool _restored = false;
  Future<void>? _restoring;

  /// True once [restore] read the backend (successfully or not).
  bool get restored => _restored;

  /// Conversations of one master, newest first. Another master's records are
  /// not in the result and cannot be reached through it.
  List<PiConversationRecord> conversations(String master) {
    final List<PiConversationRecord> list = <PiConversationRecord>[
      for (final PiConversationRecord record in _records.values)
        if (record.master == master && record.items.isNotEmpty) record,
    ];
    list.sort((PiConversationRecord a, PiConversationRecord b) => b.updatedAt.compareTo(a.updatedAt));
    return List<PiConversationRecord>.unmodifiable(list);
  }

  /// Every conversation kept, any master (diagnostics).
  int get count => _records.length;

  PiConversationRecord? record(PiConversationKey key) => _records[key.encode()];

  /// The most recently touched conversation of [master], or null.
  PiConversationRecord? latest(String master) {
    final List<PiConversationRecord> list = conversations(master);
    return list.isEmpty ? null : list.first;
  }

  /// The conversation [master] showed last; null when none was recorded.
  String? selectedId(String master) => _selected[master];

  /// What to open for [master]: the last shown conversation, else the newest.
  ///
  /// Kept for callers that only want "something to show". A selection that has
  /// no rows yet is *not* a reason to open a different conversation — use
  /// [selectedRecord] for that.
  PiConversationRecord? resumeTarget(String master) {
    final PiConversationRecord? chosen = selectedRecord(master);
    if (chosen != null && chosen.items.isNotEmpty) return chosen;
    return latest(master);
  }

  /// The conversation [master] showed last, exactly as it is.
  ///
  /// A conversation that only ever held a draft has no stored rows yet, and is
  /// still the one to reopen: it comes back as an empty record with its id, and
  /// there is deliberately **no fallback** to another conversation. Null only
  /// when nothing was ever selected for [master].
  PiConversationRecord? selectedRecord(String master) {
    final String? id = _selected[master];
    if (id == null) return null;
    final PiConversationKey key = PiConversationKey(master, id);
    return record(key) ?? PiConversationRecord(key: key, updatedAt: DateTime.fromMillisecondsSinceEpoch(0));
  }

  Future<void> select(String master, String? sessionId) async {
    if (sessionId == null) {
      _selected.remove(master);
    } else {
      _selected[master] = sessionId;
    }
    await flush();
  }

  /// Reads the document once. Never throws: an unreadable or newer payload
  /// leaves the store empty and [restored] true, so callers can carry on.
  Future<void> restore() {
    final Future<void>? running = _restoring;
    if (running != null) return running;
    final Future<void> work = _restore();
    _restoring = work;
    return work;
  }

  Future<void> _restore() async {
    try {
      final String? raw = await _backend.read(preferenceKey);
      if (raw != null && raw.isNotEmpty) _decode(raw);
    } catch (_) {
      // Corrupt JSON: start empty rather than throw at launch.
      _records.clear();
      _selected.clear();
    } finally {
      _restored = true;
    }
  }

  /// Saves one conversation, trimming it and the store to their bounds.
  ///
  /// Empty conversations are not stored: a conversation with nothing in it is
  /// the new-chat state, which needs no record.
  Future<void> save(PiConversationRecord record) async {
    final String id = record.key.encode();
    if (record.items.isEmpty) {
      _records.remove(id);
      await flush();
      return;
    }
    final _Trimmed trimmed = _trim(record);
    _records[id] = trimmed.record;
    _trimStore();
    await flush();
  }

  Future<void> remove(PiConversationKey key) async {
    _records.remove(key.encode());
    if (_selected[key.master] == key.sessionId) _selected.remove(key.master);
    await flush();
  }

  /// Forgets everything one master kept. Other masters keep theirs.
  Future<void> clearMaster(String master) async {
    _records.removeWhere((String _, PiConversationRecord record) => record.master == master);
    _selected.remove(master);
    await flush();
  }

  /// Writes the document now. Called debounced by the controller, and by every
  /// explicit select/save/remove above.
  Future<void> flush() async {
    if (!_restored) await restore();
    String payload = _encode();
    while (payload.length > maxBytes && _dropOldest()) {
      payload = _encode();
    }
    await _backend.write(preferenceKey, payload);
  }

  String _encode() => jsonEncode(<String, Object?>{
    'v': version,
    'selected': _selected,
    'conversations': <String, Object?>{
      for (final MapEntry<String, PiConversationRecord> entry in _records.entries)
        entry.key: _encodeRecord(entry.value),
    },
  });

  /// Drops the oldest conversation that is not the selected one of its master;
  /// when only selected ones are left, drops the oldest of those.
  ///
  /// Never drops the last one: a single conversation over the ceiling is kept
  /// (its rows are already bounded by [maxItems] and the text caps), because
  /// silently losing the only conversation is worse than a large document.
  bool _dropOldest() {
    if (_records.length <= 1) return false;
    final List<PiConversationRecord> all = _records.values.toList()
      ..sort((PiConversationRecord a, PiConversationRecord b) => a.updatedAt.compareTo(b.updatedAt));
    bool isSelected(PiConversationRecord record) => _selected[record.master] == record.sessionId;
    final PiConversationRecord? victim =
        all.where((PiConversationRecord record) => !isSelected(record)).firstOrNull ?? all.firstOrNull;
    if (victim == null) return false;
    _records.remove(victim.key.encode());
    if (isSelected(victim)) _selected.remove(victim.master);
    return true;
  }

  // ── bounds ───────────────────────────────────────────────────────────────

  _Trimmed _trim(PiConversationRecord record) {
    bool cut = record.truncated;
    List<ChatItem> items = record.items;
    if (items.length > maxItems) {
      items = items.sublist(items.length - maxItems);
      cut = true;
    }
    final List<ChatItem> bounded = <ChatItem>[
      for (final ChatItem item in items) _boundItem(item, () => cut = true),
    ];
    return _Trimmed(record.copyWith(items: List<ChatItem>.unmodifiable(bounded), truncated: cut));
  }

  ChatItem _boundItem(ChatItem item, void Function() onCut) {
    String cut(String text, int max) {
      if (text.length <= max) return text;
      onCut();
      return text.substring(0, max);
    }

    return switch (item) {
      UserMessageItem() => UserMessageItem(id: item.id, text: cut(item.text, maxTextChars)),
      AssistantTextItem() => AssistantTextItem(
        id: item.id,
        text: cut(item.text, maxTextChars),
        complete: item.complete,
        contentIndex: item.contentIndex,
      ),
      ThinkingItem() => ThinkingItem(id: item.id, text: cut(item.text, maxTextChars), complete: item.complete),
      ToolCardItem() => ToolCardItem(
        id: item.id,
        toolName: item.toolName,
        argsPreview: cut(item.argsPreview, maxToolOutputChars),
        output: cut(item.output, maxToolOutputChars),
        status: item.status,
        durationMs: item.durationMs,
      ),
      NoticeItem() => NoticeItem(id: item.id, text: cut(item.text, maxToolOutputChars), kind: item.kind),
    };
  }

  /// Drops the oldest conversations past [maxConversations]; the selected one
  /// of each master is kept even when it is old, so a master never resumes
  /// into nothing.
  void _trimStore() {
    if (_records.length <= maxConversations) return;
    final List<PiConversationRecord> all = _records.values.toList()
      ..sort((PiConversationRecord a, PiConversationRecord b) => a.updatedAt.compareTo(b.updatedAt));
    final Set<String> keep = <String>{
      for (final MapEntry<String, String> entry in _selected.entries)
        PiConversationKey(entry.key, entry.value).encode(),
    };
    for (final PiConversationRecord record in all) {
      if (_records.length <= maxConversations) break;
      final String id = record.key.encode();
      if (keep.contains(id)) continue;
      _records.remove(id);
    }
  }

  // ── JSON ─────────────────────────────────────────────────────────────────

  void _decode(String raw) {
    final Object? decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    if (decoded['v'] != version) return;
    final Object? selected = decoded['selected'];
    if (selected is Map) {
      for (final MapEntry<Object?, Object?> entry in selected.entries) {
        if (entry.key is String && entry.value is String) {
          _selected[entry.key! as String] = entry.value! as String;
        }
      }
    }
    final Object? conversations = decoded['conversations'];
    if (conversations is! Map) return;
    for (final MapEntry<Object?, Object?> entry in conversations.entries) {
      final Object? key = entry.key;
      if (key is! String) continue;
      final PiConversationKey? parsed = PiConversationKey.parse(key);
      final Object? value = entry.value;
      if (parsed == null || value is! Map) continue;
      final PiConversationRecord? record = _decodeRecord(parsed, value);
      if (record != null && record.items.isNotEmpty) _records[key] = record;
    }
    _trimStore();
  }

  Map<String, Object?> _encodeRecord(PiConversationRecord record) => <String, Object?>{
    'at': record.updatedAt.millisecondsSinceEpoch,
    if (record.createdAt != null) 'created': record.createdAt!.millisecondsSinceEpoch,
    if (record.piSessionId != null) 'piSession': record.piSessionId,
    if (record.truncated) 'cut': true,
    'items': <Object?>[for (final ChatItem item in record.items) _encodeItem(item)],
  };

  PiConversationRecord? _decodeRecord(PiConversationKey key, Map<Object?, Object?> value) {
    final Object? at = value['at'];
    final DateTime updatedAt = at is int
        ? DateTime.fromMillisecondsSinceEpoch(at)
        : DateTime.fromMillisecondsSinceEpoch(0);
    final Object? created = value['created'];
    final Object? items = value['items'];
    if (items is! List) return null;
    final List<ChatItem> decoded = <ChatItem>[];
    for (final Object? item in items) {
      if (item is! Map) continue;
      final ChatItem? row = _decodeItem(item);
      if (row != null) decoded.add(row);
    }
    return PiConversationRecord(
      key: key,
      updatedAt: updatedAt,
      createdAt: created is int ? DateTime.fromMillisecondsSinceEpoch(created) : null,
      piSessionId: value['piSession'] is String ? value['piSession'] as String : null,
      items: List<ChatItem>.unmodifiable(decoded),
      truncated: value['cut'] == true,
    );
  }

  Map<String, Object?> _encodeItem(ChatItem item) => switch (item) {
    UserMessageItem() => <String, Object?>{'t': 'u', 'id': item.id, 'text': item.text},
    AssistantTextItem() => <String, Object?>{
      't': 'a',
      'id': item.id,
      'text': item.text,
      if (item.complete) 'done': true,
      if (item.contentIndex != 0) 'ci': item.contentIndex,
    },
    ThinkingItem() => <String, Object?>{
      't': 'k',
      'id': item.id,
      'text': item.text,
      if (item.complete) 'done': true,
    },
    ToolCardItem() => <String, Object?>{
      't': 'c',
      'id': item.id,
      'name': item.toolName,
      if (item.argsPreview.isNotEmpty) 'args': item.argsPreview,
      if (item.output.isNotEmpty) 'out': item.output,
      'status': item.status.name,
      if (item.durationMs != null) 'ms': item.durationMs,
    },
    NoticeItem() => <String, Object?>{
      't': 'n',
      'id': item.id,
      'text': item.text,
      if (item.kind != NoticeKind.info) 'kind': item.kind.name,
    },
  };

  ChatItem? _decodeItem(Map<Object?, Object?> raw) {
    final Object? id = raw['id'];
    if (id is! String) return null;
    final Object? text = raw['text'];
    final String body = text is String ? text : '';
    return switch (raw['t']) {
      'u' => UserMessageItem(id: id, text: body),
      'a' => AssistantTextItem(
        id: id,
        text: body,
        complete: raw['done'] == true,
        contentIndex: raw['ci'] is int ? raw['ci']! as int : 0,
      ),
      'k' => ThinkingItem(id: id, text: body, complete: raw['done'] == true),
      'c' => ToolCardItem(
        id: id,
        toolName: raw['name'] is String ? raw['name']! as String : 'tool',
        argsPreview: raw['args'] is String ? raw['args']! as String : '',
        output: raw['out'] is String ? raw['out']! as String : '',
        status: ToolStatus.values.firstWhere(
          (ToolStatus status) => status.name == raw['status'],
          orElse: () => ToolStatus.ok,
        ),
        durationMs: raw['ms'] is int ? raw['ms']! as int : null,
      ),
      'n' => NoticeItem(
        id: id,
        text: body,
        kind: NoticeKind.values.firstWhere(
          (NoticeKind kind) => kind.name == raw['kind'],
          orElse: () => NoticeKind.info,
        ),
      ),
      _ => null,
    };
  }
}

class _Trimmed {
  const _Trimmed(this.record);

  final PiConversationRecord record;
}
