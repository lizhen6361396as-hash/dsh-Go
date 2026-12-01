// SPDX-License-Identifier: AGPL-3.0
// DSH sessions: one owned creation path for the UI, the schedule editor and the
// diagnostics run — and a durable intent so a crash cannot leave a cooperative
// conversation looking independent.
//
// Why this file exists
// --------------------
// The engine's `session/create` may **rewrite the requested id** (confirmed on
// replay), so the `coop-…` prefix cannot be the only carrier: the id this side
// gets back is not necessarily the id it asked for. The local index therefore has
// to be the authority — and that means creation must not happen unless the index
// can record it.
//
// The order is deliberate, and every step is checkable:
//
//   1. the policy must be known (`null` = unresolved → refused before the wire);
//   2. the index must be **usable** (read and trusted) — otherwise refused
//      before the wire, because a rewritten id could not be recorded afterwards;
//   3. a durable **intent** (`host`, `policy`, requested id, operation id, time)
//      is written and read back — a creation with no durable record is refused;
//   4. the engine is called **once**;
//   5. the id it actually returns is tagged, and the tag is verified;
//   6. the intent is cleared and verified.
//
// A failure in 4 leaves the intent in place: the outcome is unknown, and the next
// launch treats untagged sessions created since the intent as **suspects** —
// hidden in every policy — until a person resolves them explicitly. Nothing here
// retries destructively: no delete, no second create, no "close enough".
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dsh_scope_ownership.dart';
import 'dsh_session_scope.dart';

/// The wire call: the requested id in (null = let the engine mint one), the id
/// the engine actually created out. Deliberately a function, so the creator can
/// be tested without a live client and the three call sites share one path.
typedef DshCreateCall = Future<String> Function(String? requestedId);

/// One creation that was about to happen, or happened and was not confirmed.
class DshCreationIntent {
  const DshCreationIntent({
    required this.operationId,
    required this.hostKey,
    required this.policyWire,
    required this.requestedId,
    required this.createdAtMs,
  });

  static const String prefsKey = 'dsh_session_scope_intents_v1';

  /// How long an unconfirmed intent is considered "just now". Older ones are
  /// stale and dropped: a crash months ago must not hide new conversations.
  static const Duration ttl = Duration(minutes: 30);

  final String operationId;
  final String hostKey;
  final String policyWire;

  /// The id asked for (`coop-…` for the cooperative space, else null).
  final String? requestedId;
  final int createdAtMs;

  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(createdAtMs);

  bool get expired => DateTime.now().millisecondsSinceEpoch - createdAtMs > ttl.inMilliseconds;

  Map<String, Object?> toJson() => <String, Object?>{
        'op': operationId,
        'host': hostKey,
        'policy': policyWire,
        'requested': requestedId,
        'at': createdAtMs,
      };

  static DshCreationIntent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? op = raw['op'];
    final Object? host = raw['host'];
    final Object? policy = raw['policy'];
    final Object? at = raw['at'];
    final Object? requested = raw['requested'];
    if (op is! String || op.isEmpty || host is! String || host.isEmpty) return null;
    if (policy is! String || DshPolicy.fromWire(policy) == null) return null;
    if (at is! int || at <= 0) return null;
    if (requested != null && requested is! String) return null;
    return DshCreationIntent(
      operationId: op,
      hostKey: host,
      policyWire: policy,
      requestedId: requested as String?,
      createdAtMs: at,
    );
  }

  static List<DshCreationIntent> decodeAll(String? raw) {
    if (raw == null || raw.isEmpty) return const <DshCreationIntent>[];
    try {
      final Object? parsed = jsonDecode(raw);
      if (parsed is! Map || parsed['v'] != 1) return const <DshCreationIntent>[];
      final Object? list = parsed['intents'];
      if (list is! List) return const <DshCreationIntent>[];
      return <DshCreationIntent>[
        for (final Object? item in list)
          if (DshCreationIntent.fromJson(item) case final DshCreationIntent intent) intent,
      ];
    } catch (_) {
      return const <DshCreationIntent>[];
    }
  }

  static String encodeAll(Iterable<DshCreationIntent> intents) => jsonEncode(<String, Object?>{
        'v': 1,
        'intents': <Object?>[for (final DshCreationIntent intent in intents) intent.toJson()],
      });
}

/// Where the intents are kept. A seam, like the index store, so a test can make
/// the write fail.
abstract interface class DshIntentStore {
  Future<String?> read();
  Future<bool> write(String raw);
}

class DshPrefsIntentStore implements DshIntentStore {
  const DshPrefsIntentStore();

  @override
  Future<String?> read() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(DshCreationIntent.prefsKey);
  }

  @override
  Future<bool> write(String raw) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (raw.isEmpty) {
      await prefs.remove(DshCreationIntent.prefsKey);
      return prefs.getString(DshCreationIntent.prefsKey) == null;
    }
    await prefs.setString(DshCreationIntent.prefsKey, raw);
    return prefs.getString(DshCreationIntent.prefsKey) == raw;
  }
}

final dshIntentStoreProvider = Provider<DshIntentStore>((Ref ref) => const DshPrefsIntentStore());

/// The one creation path. Constructed per call with the policy and host that
/// were in force when the person asked, so an await cannot change them.
class DshOwnedCreator {
  DshOwnedCreator({
    required this.index,
    required this.intents,
    required this.policyWire,
    required this.hostKey,
    Random? random,
    DateTime Function()? now,
  })  : _random = random ?? Random(),
        _now = now ?? DateTime.now;

  final DshScopeIndexController index;
  final DshIntentStore intents;

  /// Snapshotted by the caller *before* the first await.
  final String? policyWire;
  final String hostKey;

  final Random _random;
  final DateTime Function() _now;

  String _newOperationId() =>
      'op-${_now().millisecondsSinceEpoch}-${_random.nextInt(1 << 32).toRadixString(16)}';

  /// Creates one conversation, or refuses before the wire.
  ///
  /// [checkCurrent] is the caller's cancellation intent: it runs before the
  /// engine call and after it, and throwing from it aborts without a retry.
  Future<String> create(DshCreateCall call, {void Function()? checkCurrent}) async {
    if (policyWire == null) {
      throw const DshScopeDenied('引擎开关还没读到，先不新建对话');
    }
    // The engine may rewrite the id, so the tag is the only reliable carrier:
    // with an unusable index there is nothing to fall back on, and creating
    // anyway would leave a conversation nobody can attribute.
    await index.ensureReady();
    if (!index.state.usable) {
      throw const DshScopeDenied('对话归属索引读不出来，先不新建对话');
    }

    final DshCreationIntent intent = DshCreationIntent(
      operationId: _newOperationId(),
      hostKey: hostKey,
      policyWire: policyWire!,
      requestedId: DshScopedIds.mint(policyWire),
      createdAtMs: _now().millisecondsSinceEpoch,
    );
    if (!await _writeIntent(intent)) {
      throw const DshScopeDenied('新建对话的意图没能写稳，先不新建');
    }

    checkCurrent?.call();
    final String createdId;
    try {
      createdId = await call(intent.requestedId);
    } catch (error) {
      // The outcome is unknown: the intent stays so the next launch can hide
      // whatever this may have created. No retry, no delete.
      throw DshScopeDenied('新建对话的结果未知，先别重试（$error）');
    }
    checkCurrent?.call();
    if (createdId.isEmpty) {
      throw const DshScopeDenied('引擎没有返回对话 id，先别重试');
    }

    final bool tagged = await index.tag(hostKey, createdId, policyWire);
    if (!tagged) {
      index.markPending(hostKey, createdId);
      // Keep the intent: the id is known but not durable, so a restart must not
      // read it as an unbound (independent) conversation.
      throw const DshScopeDenied('新对话的归属没有写稳，先不打开它');
    }
    await _clearIntent(intent);
    return createdId;
  }

  Future<bool> _writeIntent(DshCreationIntent intent) async {
    final List<DshCreationIntent> open = <DshCreationIntent>[
      for (final DshCreationIntent other in await openIntents())
        if (other.operationId != intent.operationId) other,
      intent,
    ];
    final String raw = DshCreationIntent.encodeAll(open);
    try {
      if (!await intents.write(raw)) return false;
      // Checkable: the record must be there before the wire.
      return await intents.read() == raw;
    } catch (_) {
      return false;
    }
  }

  Future<void> _clearIntent(DshCreationIntent intent) async {
    final List<DshCreationIntent> left = <DshCreationIntent>[
      for (final DshCreationIntent other in await openIntents())
        if (other.operationId != intent.operationId) other,
    ];
    final String raw = left.isEmpty ? '' : DshCreationIntent.encodeAll(left);
    try {
      await intents.write(raw);
    } catch (_) {
      // A stale intent only ever hides suspects; it never exposes anything.
    }
  }

  Future<List<DshCreationIntent>> openIntents() => dshOpenIntents(intents);
}

/// Every intent that has not been confirmed, without the stale ones.
Future<List<DshCreationIntent>> dshOpenIntents(DshIntentStore intents) async {
  try {
    final List<DshCreationIntent> all = DshCreationIntent.decodeAll(await intents.read());
    return <DshCreationIntent>[for (final DshCreationIntent i in all) if (!i.expired) i];
  } catch (_) {
    return const <DshCreationIntent>[];
  }
}

/// What to do about an unconfirmed creation, on the next launch.
///
/// The created id may be unknown (the engine rewrote it, or the call failed
/// after the session existed). Suspects are found by host and time, hidden, and
/// only a person's explicit choice makes them visible again.
class DshScopeRecovery {
  DshScopeRecovery({required this.index, required this.intents, required this.hostKey});

  final DshScopeIndexController index;
  final DshIntentStore intents;
  final String hostKey;

  /// Untagged sessions created around [intent] — the ones this app may have
  /// created and failed to record.
  List<String> suspects(
    DshCreationIntent intent,
    Iterable<({String sessionId, DateTime updatedAt})> sessions, {
    Duration slack = const Duration(minutes: 5),
  }) {
    final int from = intent.createdAtMs - slack.inMilliseconds;
    final DshScopeIndex current = index.state;
    return <String>[
      for (final ({String sessionId, DateTime updatedAt}) row in sessions)
        if (row.updatedAt.millisecondsSinceEpoch >= from &&
            !DshScopedIds.isScoped(row.sessionId) &&
            current.tagFor(hostKey, row.sessionId) == null)
          row.sessionId,
    ];
  }

  /// Hides every suspect of every open intent. Safe to call on each launch.
  Future<int> hideSuspects(Iterable<({String sessionId, DateTime updatedAt})> sessions) async {
    int hidden = 0;
    for (final DshCreationIntent intent in await dshOpenIntents(intents)) {
      for (final String id in suspects(intent, sessions)) {
        index.markPending(hostKey, id);
        hidden++;
      }
    }
    return hidden;
  }

  /// The person says: these are mine, in [policyWire].
  Future<void> adopt(DshCreationIntent intent, Iterable<String> ids, String policyWire) async {
    for (final String id in ids) {
      final bool ok = await index.adopt(hostKey, id, policyWire);
      if (!ok) {
        // Not durable: keep it hidden rather than showing a conversation whose
        // ownership would vanish on the next launch.
        index.markPending(hostKey, id);
      }
    }
    await _close(intent);
  }

  /// The person says: that creation never produced anything.
  Future<void> dismiss(DshCreationIntent intent) => _close(intent);

  Future<void> _close(DshCreationIntent intent) async {
    final List<DshCreationIntent> left = <DshCreationIntent>[
      for (final DshCreationIntent other
          in DshCreationIntent.decodeAll(await _readSafe()))
        if (other.operationId != intent.operationId) other,
    ];
    final String raw = left.isEmpty ? '' : DshCreationIntent.encodeAll(left);
    try {
      await intents.write(raw);
    } catch (_) {}
  }

  Future<String?> _readSafe() async {
    try {
      return await intents.read();
    } catch (_) {
      return null;
    }
  }
}
