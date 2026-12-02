// The agy conversations this device remembers: the one store behind both the
// chat page's 「会话」 sheet and the drawer's list.
//
// It is a *device* record, like the one in `pi_conversation_store.dart`: agy's own
// ACP session lives in the child process, and whether an old session can be
// reopened at all is the host's answer (`canLoadSession` — agy only advertises
// it when the CLI does). So this file never claims a session exists on the host:
// it remembers a title and an id so the person can find the conversation again,
// and the controller decides whether 「恢复会话」 is possible.
//
// Two storage keys, both written through this file:
//  * `agy.sessions` — the list as the drawer shows it: `[{id, title}]`, newest
//    first, bounded by [AgyConversations.limit]. This is the encoding the page
//    had before the drawer existed, so an existing device keeps its list.
//  * `agy.history.v1` — the transcript copy (`agy_history.dart`), which also
//    names sessions the list may not know yet (a build that saved rows before
//    it remembered a title). [AgyConversations.load] merges them.
//
// Three rules this file exists to keep:
//  1. **One encoding.** Both surfaces write the same bytes; a second list shape
//     is how "which conversation is which" starts to drift.
//  2. **RMW against the disk.** [rememberSaved] and [putRows] read the document
//     they are about to change, so a surface holding an older snapshot cannot
//     write back a conversation someone has since forgotten.
//  3. **Serialized writes.** Each read-modify-write `await`s between its read and
//     its write; two of them interleaving would let the second overwrite what the
//     first just stored. Every writer therefore runs through [_serialized], one
//     at a time, in the order they were called.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'agy_history.dart';

/// One remembered agy conversation.
class AgyConversation {
  const AgyConversation(this.id, this.title, {this.updatedAtMs = 0});

  final String id;

  /// What the person saw first, or empty for a conversation never spoken to
  /// (`AgyText.newSession` is drawn instead of an empty row).
  final String title;

  /// When the device last wrote this conversation; 0 for a row that predates
  /// the field. Only used to order the rows the history document knows about.
  final int updatedAtMs;

  Map<String, Object?> toJson() => <String, Object?>{'id': id, 'title': title};

  static AgyConversation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final Object? title = raw['title'];
    final Object? at = raw['at'];
    return AgyConversation(
      id,
      title is String ? title : '',
      updatedAtMs: at is num ? at.toInt() : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AgyConversation && other.id == id && other.title == title && other.updatedAtMs == updatedAtMs;

  @override
  int get hashCode => Object.hash(id, title, updatedAtMs);
}

abstract final class AgyConversations {
  /// The list's storage key. Kept from the version that only had the chat page's
  /// sheet, so an existing device keeps its conversations.
  static const String storageKey = 'agy.sessions';

  /// How many rows are remembered. A phone drawer does not need more, and the
  /// list is a way back to a conversation, not an archive.
  static const int limit = 12;

  /// The tail of the write queue: every writer waits for the one before it.
  ///
  /// Reads ([load], [rowsOf]) are not queued — they only look — but they can see
  /// the moment between [forget]'s two key writes. That window is a single `await`
  /// wide and settles on the next read; losing a *write* would not settle.
  static Future<void> _tail = Future<void>.value();

  /// The list as the drawer shows it: the remembered order first, then whatever
  /// only the history document knows (newest first). A session never appears
  /// twice.
  static Future<List<AgyConversation>> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<AgyConversation> rows = _decodeList(prefs.getString(storageKey));
    final AgyHistory history = AgyHistory.fromJson(prefs.getString(AgyHistory.storageKey));
    final Set<String> seen = <String>{for (final AgyConversation row in rows) row.id};
    final List<AgyConversation> knownOnly = <AgyConversation>[
      for (final AgyHistorySession session in history.sessions)
        if (!seen.contains(session.id)) AgyConversation(session.id, session.title, updatedAtMs: session.updatedAtMs),
    ]..sort((AgyConversation a, AgyConversation b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    // A title the list has not learned yet is filled in from the history copy:
    // the row is the same conversation, and an empty title reads as 新会话.
    final List<AgyConversation> titled = <AgyConversation>[
      for (final AgyConversation row in rows)
        if (row.title.isNotEmpty || history.session(row.id)?.title == null)
          row
        else
          AgyConversation(row.id, history.session(row.id)!.title, updatedAtMs: row.updatedAtMs),
    ];
    return <AgyConversation>[...titled, ...knownOnly].take(limit).toList(growable: false);
  }

  /// Replaces the whole list. Queued, so it cannot land in the middle of another
  /// writer's read-modify-write.
  static Future<void> save(List<AgyConversation> rows) => _serialized(() => _saveNow(rows));

  /// [id] goes to the front with [title]; a conversation already remembered keeps
  /// its title when the new one is empty (a later turn must not blank it).
  static List<AgyConversation> remember(List<AgyConversation> rows, String id, {String? title}) {
    if (id.isEmpty) return rows;
    String kept = title ?? '';
    if (kept.isEmpty) {
      for (final AgyConversation row in rows) {
        if (row.id == id) {
          kept = row.title;
          break;
        }
      }
    }
    return <AgyConversation>[
      AgyConversation(id, kept),
      ...rows.where((AgyConversation row) => row.id != id),
    ].take(limit).toList();
  }

  /// Read-modify-write: remembers [id] against the document **on disk**.
  ///
  /// [remember] only knows the rows its caller holds in memory, so a surface that
  /// read the list earlier would write a conversation the drawer has since
  /// forgotten straight back. This reads first, so forgetting stays forgotten.
  static Future<List<AgyConversation>> rememberSaved(String id, {String? title}) => _serialized(() async {
    final List<AgyConversation> next = remember(await load(), id, title: title);
    await _saveNow(next);
    return next;
  });

  /// Drops one conversation from *this device*: the list row and the transcript
  /// copy, in one queued step, so neither surface can bring it back.
  ///
  /// The agy session itself belongs to the host; this only forgets the way back.
  /// A turn that is still running can write the id again — this is a local
  /// convenience record, never the conversation.
  static Future<void> forget(String id) => _serialized(() => _forgetNow(id));

  /// Writes one conversation's lines back, against the document **on disk**.
  ///
  /// Read-modify-write, like [rememberSaved]: a page that rewrites the whole
  /// document from a copy it read earlier would put a conversation the drawer has
  /// since forgotten straight back (`agy.history.v1` is what [load] merges ids
  /// from). This touches [id]'s entry only.
  ///
  /// Bounding is the caller's rule: this stores exactly the rows it is given, and
  /// a page that must not shrink a conversation keeps its own "only grow" check
  /// (see the chat page's `_saveHistory`). Nothing here starts, stops or resumes
  /// anything.
  static Future<void> putRows(
    String id, {
    required String title,
    required List<AgyHistoryRow> rows,
    int? atMs,
  }) => _serialized(() => _putRowsNow(id, title: title, rows: rows, atMs: atMs));

  /// The stored lines of one conversation, for the read-only view the drawer
  /// shows when the session cannot be reopened. Empty when nothing was kept.
  static Future<List<AgyHistoryRow>> rowsOf(String id) async {
    if (id.isEmpty) return const <AgyHistoryRow>[];
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return AgyHistory.fromJson(prefs.getString(AgyHistory.storageKey)).rowsOf(id);
    } catch (_) {
      return const <AgyHistoryRow>[];
    }
  }

  // ── queued writers ─────────────────────────────────────────────────────────

  static Future<void> _saveNow(List<AgyConversation> rows) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode(rows.take(limit).map((AgyConversation row) => row.toJson()).toList()),
      );
    } catch (_) {
      // Storage full or unavailable: the next write tries again.
    }
  }

  static Future<void> _forgetNow(String id) async {
    if (id.isEmpty) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<AgyConversation> rows = _decodeList(prefs.getString(storageKey));
      await prefs.setString(
        storageKey,
        jsonEncode(
          rows
              .where((AgyConversation row) => row.id != id)
              .take(limit)
              .map((AgyConversation row) => row.toJson())
              .toList(),
        ),
      );
      final String? raw = prefs.getString(AgyHistory.storageKey);
      if (raw == null || raw.isEmpty) return;
      final AgyHistory history = AgyHistory.fromJson(raw);
      if (history.session(id) == null) return;
      history.remove(id);
      await prefs.setString(AgyHistory.storageKey, history.toJson());
    } catch (_) {
      // Nothing was deleted, and the next read shows the row again.
    }
  }

  static Future<void> _putRowsNow(
    String id, {
    required String title,
    required List<AgyHistoryRow> rows,
    int? atMs,
  }) async {
    if (id.isEmpty) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final AgyHistory history = AgyHistory.fromJson(prefs.getString(AgyHistory.storageKey));
      history.put(
        id,
        title: title,
        rows: rows,
        atMs: atMs ?? DateTime.now().millisecondsSinceEpoch,
      );
      await prefs.setString(AgyHistory.storageKey, history.toJson());
    } catch (_) {
      // Storage full or unavailable: the next save tries again.
    }
  }

  /// Runs [action] after every writer already queued, and makes the next one wait
  /// for it. A failure is passed to the caller and does not block the queue.
  static Future<T> _serialized<T>(Future<T> Function() action) {
    final Future<T> run = _tail.then((_) => action());
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  static List<AgyConversation> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const <AgyConversation>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const <AgyConversation>[];
      final List<AgyConversation> out = <AgyConversation>[];
      for (final Object? entry in decoded) {
        final AgyConversation? row = AgyConversation.fromJson(entry);
        if (row != null && out.every((AgyConversation kept) => kept.id != row.id)) out.add(row);
      }
      return out.take(limit).toList();
    } catch (_) {
      // A broken copy is an empty copy; the conversation itself is the agent's.
      return const <AgyConversation>[];
    }
  }
}
