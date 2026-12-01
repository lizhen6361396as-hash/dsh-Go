// SPDX-License-Identifier: AGPL-3.0
// DSH sessions: who owns a conversation, and what the policy lets it do.
//
// Two carriers, in this order
// ---------------------------
// 1. **The session id itself** (durable, engine-native). `session/create` takes
//    a caller-supplied `sessionId` (the engine's own tests do it:
//    `runtime/tests/schedule-remote-origin-live.mjs` creates `schedule-live`).
//    A cooperative conversation is therefore created as `coop-<millis>-<n>`:
//    the owner travels with the id, inside the engine's own store. No local
//    state to evict, corrupt or lose on reinstall, and the engine's answer is
//    checked — if it hands back a different id, this falls through to (2).
// 2. **A local index**, for what the id cannot carry: ids an engine rewrote, and
//    sessions created before this existed. The index is deliberately paranoid:
//
//      * **never evicts** — a dropped tag would turn a known cooperative
//        conversation into an "unbound" one, which reads as independent and
//        would expose it. Growth is bounded by real conversations, not by a cap.
//      * **fail-closed** — until it is loaded *and* trusted, nothing is visible
//        or promptable in any policy. Corrupt JSON or an unreadable store is not
//        "no tags"; it is "unknown", and unknown is refused.
//      * **never overwrites what it could not read** — a corrupt value is kept
//        as it is, so a later build or the person can still recover it.
//      * **serialized, checked writes** — one write at a time, read back and
//        compared; a write that does not land leaves the session *pending*,
//        hidden until it is explicitly recovered.
//      * **host-scoped keys** (`kind:id/sessionId`) so two hosts that both use
//        `s-1` never collide.
//
// Unbound is independent — that is what every conversation created before this
// existed is, and the only reading that keeps an installed device unchanged.
//
// v30: one space, and the tag is history
// -------------------------------------
// v29 scoped DSH conversations by the delegation policy, so a `coop-` id or a
// `cooperative` tag meant "not visible under independent". That policy is gone
// (delegation is derived by the native side and never persisted), so the tag is
// now a **historical marker**: `cooperative` and `independent` both belong to
// the one space, and a conversation v29 created under the cooperative policy is
// listed, selectable and promptable exactly like any other. Nothing writes a new
// `cooperative` tag or a `coop-` id any more; both stay readable so the rows and
// ids already on a device keep resolving instead of disappearing.
//
// What survives untouched is the fail-closed half, which was never about the
// policy: an unresolved readback, an unreadable index, a pending tag and a
// conflicting one expose and dispatch nothing.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dsh_session_scope.dart';
import '../pi_mode/engine_policy_watch.dart';

/// Thrown when the policy forbids an operation on this session.
///
/// A typed refusal on purpose: the send path turns it into a message instead of
/// a silent no-op, and a caller can tell it apart from a transport failure.
class DshScopeDenied implements Exception {
  const DshScopeDenied(this.reason, {this.sessionId});

  final String reason;
  final String? sessionId;

  @override
  String toString() => 'DshScopeDenied($reason${sessionId == null ? '' : ', $sessionId'})';
}

/// How a session's owner was established.
enum DshOwnerSource {
  /// The id carries it (`coop-…`): durable, nothing local involved.
  id,

  /// The local index knows it.
  indexed,

  /// Nothing claims it: a legacy conversation, which is the independent space.
  unbound,

  /// The id says one policy and the index another. Refused, never resolved by
  /// guessing — this is exactly the case a silent merge would get wrong.
  conflict,

  /// The index could not be read or written, or is still loading.
  unknown,
}

/// One session's ownership, as an entry point sees it.
class DshOwner {
  const DshOwner(this.policy, this.source);

  /// `independent` | `cooperative`, or null when unknown/conflicting.
  final String? policy;
  final DshOwnerSource source;

  bool get known => policy != null;
}

/// The durable id carrier.
abstract final class DshScopedIds {
  /// Prefix that marks a cooperative conversation. Chosen to be valid for the
  /// engine (its own tests use plain `[a-z0-9-]` ids) and to sort apart.
  static const String cooperativePrefix = 'coop-';

  /// True when [sessionId] carries its own owner.
  static bool isScoped(String sessionId) => sessionId.startsWith(cooperativePrefix);

  /// The policy an id carries, or null when it carries none.
  static String? ownerOf(String sessionId) =>
      isScoped(sessionId) ? DshPolicy.cooperative.wire : null;

  /// The id to ask the engine for, or null to let it mint one.
  ///
  /// Only a `cooperative` wire is marked, and since v30 nothing passes one: the
  /// single space keeps the engine's own ids, so no new `coop-` id is minted.
  /// The prefix stays recognised (see [isScoped]) for the conversations v29
  /// created under that policy.
  static String? mint(String? policyWire, {int? millis, Random? random}) {
    if (policyWire != DshPolicy.cooperative.wire) return null;
    final int stamp = millis ?? DateTime.now().millisecondsSinceEpoch;
    final int tail = (random ?? Random()).nextInt(1 << 20);
    return '$cooperativePrefix$stamp-$tail';
  }
}

/// The local index: tags per host+session, plus what could not be written.
class DshScopeIndex {
  DshScopeIndex({
    Map<String, String> tags = const <String, String>{},
    Set<String> pending = const <String>{},
    this.ready = true,
    this.trusted = true,
    this.error,
  })  : tags = Map<String, String>.unmodifiable(tags),
        pending = Set<String>.unmodifiable(pending);

  /// Not loaded yet, or the store could not be read: nothing is known.
  static final DshScopeIndex unloaded = DshScopeIndex(ready: false, trusted: false);

  /// A value that could not be parsed: kept as-is on disk, nothing known.
  static DshScopeIndex corrupt(Object error) =>
      DshScopeIndex(ready: true, trusted: false, error: '$error');

  static const String prefsKey = 'dsh_session_scope_index_v2';

  final Map<String, String> tags;

  /// Sessions whose tag could not be written: hidden until an explicit recovery
  /// names their owner.
  final Set<String> pending;

  /// True once a read completed (successfully or not).
  final bool ready;

  /// True when the value was understood. False means: do not expose anything.
  final bool trusted;

  final String? error;

  /// `kind:id/sessionId` — host-scoped so two hosts cannot collide.
  static String keyOf(String hostKey, String sessionId) => '$hostKey/$sessionId';

  bool get usable => ready && trusted;

  /// The tag for one session, ignoring the id carrier.
  String? tagFor(String hostKey, String sessionId) => tags[keyOf(hostKey, sessionId)];

  bool isPending(String hostKey, String sessionId) => pending.contains(keyOf(hostKey, sessionId));

  /// Where [sessionId] on [hostKey] belongs.
  ///
  /// Fail-closed **first**: an index that was not read, or that could not be
  /// trusted, exposes nothing at all — not even an id that carries its own owner
  /// (`coop-…`). The id is engine-native, but "may this be listed and prompted"
  /// is answered for the local list, and an unreadable index is not "no tags";
  /// it is "unknown", and unknown is refused.
  DshOwner ownerOf(String hostKey, String sessionId) {
    final String? fromId = DshScopedIds.ownerOf(sessionId);
    final String? fromIndex = tags[keyOf(hostKey, sessionId)];
    if (!usable) return const DshOwner(null, DshOwnerSource.unknown);
    if (fromId != null && fromIndex != null && fromId != fromIndex) {
      return const DshOwner(null, DshOwnerSource.conflict);
    }
    // The id carrier wins over the tag: it is durable and engine-native.
    if (fromId != null) return DshOwner(fromId, DshOwnerSource.id);
    if (isPending(hostKey, sessionId)) return const DshOwner(null, DshOwnerSource.unknown);
    if (fromIndex != null) return DshOwner(fromIndex, DshOwnerSource.indexed);
    // Nothing claims it: a conversation from before this existed.
    return DshOwner(DshPolicy.independent.wire, DshOwnerSource.unbound);
  }

  /// May [sessionId] be listed, selected or prompted?
  ///
  /// One space since v30, so [policyWire] no longer narrows anything: a `coop-`
  /// id or a `cooperative` tag from v29 is as visible as an independent one.
  /// The fail-closed half is unchanged — a null policy (the native readback has
  /// not resolved), an untrusted index, a pending tag and a conflicting one are
  /// all false, whatever the id says.
  bool visibleTo(String? policyWire, String hostKey, String sessionId) {
    if (policyWire == null) return false;
    return ownerOf(hostKey, sessionId).known;
  }

  DshScopeIndex withTag(String hostKey, String sessionId, String policyWire) {
    final String key = keyOf(hostKey, sessionId);
    final Map<String, String> next = Map<String, String>.from(tags);
    next[key] = policyWire;
    final Set<String> stillPending = Set<String>.from(pending)..remove(key);
    return DshScopeIndex(
      tags: next,
      pending: stillPending,
      ready: ready,
      trusted: trusted,
      error: error,
    );
  }

  DshScopeIndex withPending(String hostKey, String sessionId) {
    final Set<String> next = Set<String>.from(pending)..add(keyOf(hostKey, sessionId));
    return DshScopeIndex(tags: tags, pending: next, ready: ready, trusted: trusted, error: error);
  }

  DshScopeIndex without(String hostKey, String sessionId) {
    final String key = keyOf(hostKey, sessionId);
    if (!tags.containsKey(key) && !pending.contains(key)) return this;
    final Map<String, String> next = Map<String, String>.from(tags)..remove(key);
    final Set<String> stillPending = Set<String>.from(pending)..remove(key);
    return DshScopeIndex(
      tags: next,
      pending: stillPending,
      ready: ready,
      trusted: trusted,
      error: error,
    );
  }

  String encode() => jsonEncode(<String, Object?>{
        'v': 2,
        'tags': tags,
        'pending': pending.toList(growable: false),
      });

  /// A read result: `ok` when understood, `corrupt` when it must not be trusted.
  ///
  /// Nothing is guessed: an unknown version, a malformed map or a bad tag makes
  /// the whole value untrusted rather than partially believed.
  static ({DshScopeIndex index, bool ok}) decode(String? raw) {
    if (raw == null || raw.isEmpty) return (index: DshScopeIndex(), ok: true);
    try {
      final Object? parsed = jsonDecode(raw);
      if (parsed is! Map) return (index: DshScopeIndex.corrupt('not a map'), ok: false);
      if (parsed['v'] != 2) return (index: DshScopeIndex.corrupt('version ${parsed['v']}'), ok: false);
      final Object? tags = parsed['tags'];
      final Object? pending = parsed['pending'];
      if (tags is! Map) return (index: DshScopeIndex.corrupt('tags not a map'), ok: false);
      final Map<String, String> kept = <String, String>{};
      for (final MapEntry<Object?, Object?> entry in tags.entries) {
        final Object? key = entry.key;
        final Object? value = entry.value;
        if (key is! String || key.isEmpty || value is! String) {
          return (index: DshScopeIndex.corrupt('bad tag entry'), ok: false);
        }
        if (DshPolicy.fromWire(value) == null) {
          return (index: DshScopeIndex.corrupt('unknown policy $value'), ok: false);
        }
        kept[key] = value;
      }
      final Set<String> keptPending = <String>{};
      if (pending is List) {
        for (final Object? item in pending) {
          if (item is! String || item.isEmpty) {
            return (index: DshScopeIndex.corrupt('bad pending entry'), ok: false);
          }
          keptPending.add(item);
        }
      } else if (pending != null) {
        return (index: DshScopeIndex.corrupt('pending not a list'), ok: false);
      }
      return (index: DshScopeIndex(tags: kept, pending: keptPending), ok: true);
    } catch (error) {
      return (index: DshScopeIndex.corrupt(error), ok: false);
    }
  }

  Map<String, Object?> report(String? policyWire) => <String, Object?>{
        'policy': policyWire,
        'ready': ready,
        'trusted': trusted,
        'error': error,
        'tagged': tags.length,
        'pending': pending.length,
        'independent': tags.values.where((String v) => v == DshPolicy.independent.wire).length,
        'cooperative': tags.values.where((String v) => v == DshPolicy.cooperative.wire).length,
      };
}

/// The questions an entry point asks, bound to one readback and one host.
class DshScopeGate {
  const DshScopeGate({
    required this.policyWire,
    required this.index,
    required this.hostKey,
  });

  final String? policyWire;
  final DshScopeIndex index;
  final String hostKey;

  /// The list, a deep link, a restore: may this session be shown or opened?
  bool visible(String sessionId) => index.visibleTo(policyWire, hostKey, sessionId);

  /// A new conversation: may one be created at all? Only once the readback has
  /// resolved — creating before that would write a conversation nobody can name.
  bool get mayCreate => policyWire != null;

  /// The send path: refuses everything while the readback — or the index — is
  /// unknown, and refuses a conversation whose ownership contradicts itself.
  ///
  /// It no longer refuses a conversation because a v29 tag says `cooperative`:
  /// there is one space, so that tag is history, not a wall.
  void requirePrompt(String sessionId) {
    if (policyWire == null) {
      throw DshScopeDenied('引擎开关还没读到，这条消息没有发送', sessionId: sessionId);
    }
    final DshOwner owner = index.ownerOf(hostKey, sessionId);
    if (owner.source == DshOwnerSource.conflict) {
      throw DshScopeDenied('这条对话的归属自相矛盾，先别发送', sessionId: sessionId);
    }
    if (!owner.known) {
      throw DshScopeDenied(
        index.usable ? '这条对话的归属还没写稳，先别发送' : '对话归属索引读不出来，先别发送',
        sessionId: sessionId,
      );
    }
  }

  Map<String, Object?> report() => index.report(policyWire);
}

/// The DSH session policy, taken from the one native readback.
///
/// v29 read a persisted delegation policy here, so a cooperative space could
/// scope DSH conversations. v30 has **one** space: the 「独立 / 协作」 choice is
/// gone and delegation is derived by the native side, so this projection is the
/// single space — `independent` — as soon as the readback resolves.
///
/// What is kept is the fail-closed half: while that readback has not succeeded
/// the answer is null, and null refuses creation, selection, listing and every
/// prompt, so a build without the mode channel never guesses a space. The
/// cooperative key stays readable in [DshScopeIndex] for the conversations v29
/// tagged; nothing writes it any more.
final dshPolicyWireProvider = Provider<String?>((Ref ref) {
  final EnginePolicyState mode = ref.watch(enginePolicyWatchProvider);
  return mode.dispatchAllowed ? DshPolicy.independent.wire : null;
});

/// Where the index is kept. A seam, so a test can make the store fail without
/// pretending a real preference write did.
abstract interface class DshScopeStore {
  Future<String?> read();

  /// True only when the value is durable — the controller writes, then reads it
  /// back and compares.
  Future<bool> write(String raw);
}

/// The real store: one preference value, version 2.
class DshPrefsScopeStore implements DshScopeStore {
  const DshPrefsScopeStore();

  @override
  Future<String?> read() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(DshScopeIndex.prefsKey);
  }

  @override
  Future<bool> write(String raw) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(DshScopeIndex.prefsKey, raw);
    return prefs.getString(DshScopeIndex.prefsKey) == raw;
  }
}

final dshScopeStoreProvider = Provider<DshScopeStore>((Ref ref) => const DshPrefsScopeStore());

/// The index, restored once per launch, written one at a time and checked.
class DshScopeIndexController extends Notifier<DshScopeIndex> {
  Future<void> _writeTail = Future<void>.value();
  Future<void>? _restored;

  DshScopeStore get _store => ref.read(dshScopeStoreProvider);

  @override
  DshScopeIndex build() {
    unawaited(ensureReady());
    return DshScopeIndex.unloaded;
  }

  /// Re-reads the index after a read failure, without touching what is on disk.
  ///
  /// The explicit recovery for "the preferences store would not answer": the
  /// person (or the next launch) asks again, and nothing is written — so a value
  /// that could not be read is never lost to a rewrite.
  Future<bool> reload() async {
    _restored = null;
    await ensureReady();
    return state.usable;
  }

  /// Completes when the index was read once (successfully or not).
  ///
  /// Callers that must not act on an unloaded index — a test, a page that is
  /// about to list sessions — can wait for it; everything else fails closed on
  /// its own.
  Future<void> ensureReady() => _restored ??= _restore();

  Future<void> _restore() async {
    try {
      final ({DshScopeIndex index, bool ok}) read = DshScopeIndex.decode(await _store.read());
      state = read.index;
    } catch (error) {
      // An unreadable store is not "no tags": nothing is known, so nothing is
      // exposed until a later read succeeds.
      state = DshScopeIndex(ready: false, trusted: false, error: '$error');
    }
  }

  /// Records that [sessionId] was created by [policyWire] on [hostKey].
  ///
  /// The tag is applied to the in-memory state first and then written; a write
  /// that does not land is reported as false, and the caller marks the session
  /// **pending** (hidden) instead of claiming an ownership the next launch would
  /// not see.
  Future<bool> tag(String hostKey, String sessionId, String? policyWire) async {
    if (policyWire == null || sessionId.isEmpty || hostKey.isEmpty) return false;
    // An id that carries its owner needs no local tag; a tag may not contradict
    // it, which is the conflict the gate refuses rather than resolves.
    final String? fromId = DshScopedIds.ownerOf(sessionId);
    if (fromId != null) return fromId == policyWire;
    state = state.withTag(hostKey, sessionId, policyWire);
    return _writeChecked();
  }

  /// Drops a tag when its conversation is confirmed gone.
  Future<void> forget(String hostKey, String sessionId) async {
    final DshScopeIndex next = state.without(hostKey, sessionId);
    if (identical(next, state)) return;
    state = next;
    await _writeChecked();
  }

  /// Explicit recovery for a pending session: the person names its policy.
  Future<bool> adopt(String hostKey, String sessionId, String? policyWire) async {
    if (policyWire == null) return false;
    state = state.withTag(hostKey, sessionId, policyWire);
    return _writeChecked();
  }

  /// One write at a time, read back by the store and compared.
  Future<bool> _writeChecked() {
    final Future<bool> result = _writeTail.then((_) => _writeOnce());
    _writeTail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<bool> _writeOnce() async {
    final DshScopeIndex snapshot = state;
    // A value that could not be read is never replaced: it may still be the
    // only record of other conversations.
    if (!snapshot.trusted) return false;
    try {
      return await _store.write(snapshot.encode());
    } catch (_) {
      return false;
    }
  }

  /// Marks a session pending after a write that did not land.
  void markPending(String hostKey, String sessionId) {
    state = state.withPending(hostKey, sessionId);
  }
}

final dshScopeIndexProvider =
    NotifierProvider<DshScopeIndexController, DshScopeIndex>(DshScopeIndexController.new);

/// The gate for the current policy — what every entry point should use.
///
/// A `WidgetRef` is not a `Ref`, so a UI caller builds the same gate from its
/// own reads: `DshScopeGate(policyWire: ref.read(dshPolicyWireProvider),
/// index: ref.read(dshScopeIndexProvider),
/// hostKey: ref.read(activeHostKeyProvider))`.
DshScopeGate dshScopeGate(Ref ref, {required String hostKey}) => DshScopeGate(
      policyWire: ref.read(dshPolicyWireProvider),
      index: ref.read(dshScopeIndexProvider),
      hostKey: hostKey,
    );

/// Tags a freshly created session, and says whether it may be opened **now**.
///
/// [policyWire] is the value snapshotted *before* the engine call; it is written
/// as the tag, so the conversation keeps the marker it was created under.
/// [currentPolicyWire] is what is in force when the call returns — in v30 the one
/// space, so a tag no longer decides whether the conversation may be opened; only
/// an **unresolved** readback does (null answers false, and the conversation stays
/// hidden until the switches are read).
///
/// False also means "pending" — the tag could not be made durable, so the
/// session is hidden until an explicit recovery.
Future<bool> dshRegisterCreatedSession(
  Ref ref,
  String sessionId, {
  required String? policyWire,
  required String hostKey,
}) =>
    dshRegisterCreatedSessionIn(
      sessionId: sessionId,
      policyWire: policyWire,
      currentPolicyWire: ref.read(dshPolicyWireProvider),
      hostKey: hostKey,
      controller: ref.read(dshScopeIndexProvider.notifier),
      index: () => ref.read(dshScopeIndexProvider),
    );

/// The same registration with its dependencies named, so a test can drive it
/// without a `Ref`.
Future<bool> dshRegisterCreatedSessionIn({
  required String sessionId,
  required String? policyWire,
  required String? currentPolicyWire,
  required String hostKey,
  required DshScopeIndexController controller,
  required DshScopeIndex Function() index,
}) async {
  if (policyWire == null) return false;
  final bool tagged = await controller.tag(hostKey, sessionId, policyWire);
  if (!tagged) {
    controller.markPending(hostKey, sessionId);
    return false;
  }
  // Safe to show only under the policy that is in force now; the snapshot keeps
  // the ownership it was created with.
  return index().visibleTo(currentPolicyWire, hostKey, sessionId);
}
