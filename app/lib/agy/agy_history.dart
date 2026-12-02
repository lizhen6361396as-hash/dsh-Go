// The agy conversation kept on this device — the same rule the kept Pi history
// followed (`pi_conversation_store.dart`): the rows belong to the app, so reopening a
// session shows what was said even when the agent cannot replay it.
//
// Nothing here talks to agy and nothing here is authoritative about the
// agent's own history: it is a local, bounded copy of the lines this app
// rendered (the person's text and the agent's answer, never tool payloads).
library;

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show AssistantChatItem, ChatItem, UserChatItem;

/// One stored line: `u` = the person, `a` = the agent.
class AgyHistoryRow {
  const AgyHistoryRow(this.kind, this.text);

  final String kind;
  final String text;

  bool get isUser => kind == 'u';

  Map<String, Object?> toJson() => <String, Object?>{'k': kind, 't': text};

  static AgyHistoryRow? fromJson(Object? value) {
    if (value is! Map) return null;
    final String kind = value['k'] is String ? value['k']! as String : '';
    final String text = value['t'] is String ? value['t']! as String : '';
    if ((kind != 'u' && kind != 'a') || text.isEmpty) return null;
    return AgyHistoryRow(kind, text);
  }
}

/// The rows of one session plus when it was last touched.
class AgyHistorySession {
  AgyHistorySession({required this.id, this.title = '', this.updatedAtMs = 0, this.rows = const <AgyHistoryRow>[]});

  final String id;
  final String title;
  final int updatedAtMs;
  final List<AgyHistoryRow> rows;

  Map<String, Object?> toJson() => <String, Object?>{
        'title': title,
        'at': updatedAtMs,
        'rows': rows.map((AgyHistoryRow row) => row.toJson()).toList(growable: false),
      };

  static AgyHistorySession? fromJson(String id, Object? value) {
    if (value is! Map) return null;
    final List<AgyHistoryRow> rows = <AgyHistoryRow>[];
    final Object? raw = value['rows'];
    if (raw is List) {
      for (final Object? row in raw) {
        final AgyHistoryRow? parsed = AgyHistoryRow.fromJson(row);
        if (parsed != null) rows.add(parsed);
      }
    }
    return AgyHistorySession(
      id: id,
      title: value['title'] is String ? value['title']! as String : '',
      updatedAtMs: value['at'] is num ? (value['at']! as num).toInt() : 0,
      rows: List<AgyHistoryRow>.unmodifiable(rows),
    );
  }
}

/// The bounded store: at most [maxSessions] sessions, [maxRowsPerSession]
/// lines each, [maxTextPerRow] characters per line. Old sessions fall off.
class AgyHistory {
  AgyHistory._(this._sessions);

  static const String storageKey = 'agy.history.v1';
  static const int maxSessions = 8;
  static const int maxRowsPerSession = 200;
  static const int maxTextPerRow = 4000;

  final Map<String, AgyHistorySession> _sessions;

  static AgyHistory empty() => AgyHistory._(<String, AgyHistorySession>{});

  /// Parses the stored document. A malformed document is an empty history, never
  /// a crash: this is a convenience copy, not the conversation itself.
  static AgyHistory fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return empty();
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return empty();
      final Object? sessions = decoded['sessions'];
      if (sessions is! Map) return empty();
      final Map<String, AgyHistorySession> parsed = <String, AgyHistorySession>{};
      sessions.forEach((Object? key, Object? value) {
        if (key is! String) return;
        final AgyHistorySession? session = AgyHistorySession.fromJson(key, value);
        if (session != null) parsed[key] = session;
      });
      return AgyHistory._(parsed);
    } catch (_) {
      return empty();
    }
  }

  String toJson() => jsonEncode(<String, Object?>{
        'v': 1,
        'sessions': _sessions.map((String id, AgyHistorySession session) => MapEntry<String, Object?>(id, session.toJson())),
      });

  /// Every kept session, in no particular order: the drawer's list sorts what it
  /// shows, and a caller that has no list key still finds the ids here.
  Iterable<AgyHistorySession> get sessions => _sessions.values;

  AgyHistorySession? session(String? id) => id == null ? null : _sessions[id];

  List<AgyHistoryRow> rowsOf(String? id) => session(id)?.rows ?? const <AgyHistoryRow>[];

  /// The most recently written session, which is what a page opens on.
  AgyHistorySession? get latest {
    AgyHistorySession? best;
    for (final AgyHistorySession session in _sessions.values) {
      if (best == null || session.updatedAtMs > best.updatedAtMs) best = session;
    }
    return best;
  }

  /// Writes one session and drops the oldest beyond [maxSessions].
  void put(String id, {required String title, required List<AgyHistoryRow> rows, required int atMs}) {
    if (id.isEmpty) return;
    final List<AgyHistoryRow> kept = rows.length <= maxRowsPerSession
        ? rows
        : rows.sublist(rows.length - maxRowsPerSession);
    _sessions[id] = AgyHistorySession(
      id: id,
      title: title,
      updatedAtMs: atMs,
      rows: List<AgyHistoryRow>.unmodifiable(
        kept.map((AgyHistoryRow row) => AgyHistoryRow(
              row.kind,
              row.text.length <= maxTextPerRow ? row.text : row.text.substring(0, maxTextPerRow),
            )),
      ),
    );
    if (_sessions.length > maxSessions) {
      final List<String> order = _sessions.keys.toList()
        ..sort((String a, String b) => _sessions[a]!.updatedAtMs.compareTo(_sessions[b]!.updatedAtMs));
      for (final String id in order.take(_sessions.length - maxSessions)) {
        _sessions.remove(id);
      }
    }
  }

  void remove(String id) => _sessions.remove(id);
}

/// The rows a transcript has that are worth keeping: what the person typed and
/// what the agent answered. Tool rows are deliberately dropped — they are
/// evidence of a run, not the conversation.
List<AgyHistoryRow> agyHistoryRowsOf(List<ChatItem> items) {
  final List<AgyHistoryRow> rows = <AgyHistoryRow>[];
  for (final ChatItem item in items) {
    if (item is UserChatItem) {
      if (item.text.trim().isNotEmpty) rows.add(AgyHistoryRow('u', item.text));
    } else if (item is AssistantChatItem) {
      if (item.text.trim().isNotEmpty) rows.add(AgyHistoryRow('a', item.text));
    }
  }
  return rows;
}
