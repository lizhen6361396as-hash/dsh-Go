// SPDX-License-Identifier: AGPL-3.0
// DSH sessions: where "which conversation is mine" is decided, and how the
// engine policy scopes it without migrating anything.
//
// This file is a **projection**, not a new store. The real entry points stay
// where they are:
//
//   * selection storage — `CurrentSessionController` in `state/sessions_state.dart`:
//     `last_session_selection` holds `{"host": "kind:id", "sessionId": "..."}`
//     (legacy `last_session_id` is still read once); `_restore()` reads it at
//     build time, `select()`/`_persist()` write it.
//   * session creation — `createSessionInWorkspace(client, workspaceId, cwd:)`
//     in `state/workspaces_state.dart` (the one place the chat flow creates a
//     conversation), plus `client.createSession(...)` in the schedule editor
//     and diagnostics.
//   * listing — `client.listSessions()` (`sessions_state.dart`).
//   * what the chat shows — `currentSessionProvider` (`sessions_state.dart`).
//
// None of them knows about the engine policy today, so an independent and a
// cooperative DSH run would share one selection key: the cooperative chat would
// reopen the independent conversation (and write into it). The minimal safe fix
// is the one the DSH engine used before delegation existed: the policy decides a
// *scope*, the independent scope keeps the existing key byte-for-byte (so nothing
// migrates), a cooperative scope gets its own key, and an unknown policy neither
// creates nor selects.
//
// Wiring it is three lines in `CurrentSessionController`, listed in
// `dsh_session_scope.dart`'s tail comment; the pure rules below are what a test
// can pin without a live engine.

/// The engine policy, as this side needs it — the same wire values as
/// `DelegationPolicy` in the lifecycle tree.
enum DshPolicy {
  independent('independent'),
  cooperative('cooperative');

  const DshPolicy(this.wire);

  final String wire;

  /// Anything else — including null — is unknown, never a default.
  static DshPolicy? fromWire(String? raw) {
    final String value = (raw ?? '').trim().toLowerCase();
    for (final DshPolicy policy in values) {
      if (policy.wire == value) return policy;
    }
    return null;
  }
}

/// One scope of DSH conversations: which key holds the selection, and whether
/// the app may create or select at all.
class DshSessionScope {
  const DshSessionScope._({
    required this.policy,
    required this.selectionKey,
    required this.dispatchAllowed,
    required this.reason,
  });

  /// The key `CurrentSessionController` has always used. Unchanged on purpose:
  /// every device that never switches policy keeps its selection.
  static const String legacySelectionKey = 'last_session_selection';

  /// The v4 key, still read once by the controller. It is not scoped: an old id
  /// has no host binding, so it stays a compatibility path for the independent
  /// scope only.
  static const String legacyUnboundKey = 'last_session_id';

  final DshPolicy? policy;

  /// Null when the policy is unknown: nothing may be read or written under it.
  final String? selectionKey;

  /// False while the policy is unknown: a new session is not created and a
  /// selection is not made.
  final bool dispatchAllowed;

  final String? reason;

  /// The independent scope, and what a device with no policy wiring sees today.
  static const DshSessionScope legacy = DshSessionScope._(
    policy: DshPolicy.independent,
    selectionKey: legacySelectionKey,
    dispatchAllowed: true,
    reason: null,
  );

  /// Projects the authoritative policy onto a scope.
  static DshSessionScope resolve({required String? policyWire}) {
    final DshPolicy? policy = DshPolicy.fromWire(policyWire);
    if (policy == null) {
      return const DshSessionScope._(
        policy: null,
        selectionKey: null,
        dispatchAllowed: false,
        reason: '引擎开关还没读到，先不创建或切换对话',
      );
    }
    if (policy == DshPolicy.independent) return legacy;
    return const DshSessionScope._(
      policy: DshPolicy.cooperative,
      selectionKey: 'last_session_selection:cooperative',
      dispatchAllowed: true,
      reason: null,
    );
  }

  /// True when a stored selection of *this* scope may be restored.
  ///
  /// The legacy unbound id is only for the independent scope: a cooperative run
  /// must not adopt an id typed before the policy existed.
  bool acceptsUnboundLegacy() => dispatchAllowed && policy == DshPolicy.independent;

  /// The value to store: unchanged shape, so an older build can still read the
  /// independent key.
  Map<String, Object?> encode({required String hostKey, required String? sessionId}) =>
      <String, Object?>{'host': hostKey, 'sessionId': sessionId};

  /// The session id a stored value names for this scope, or null when the value
  /// belongs to another host, another scope, or cannot be read.
  ///
  /// An explicit new-chat choice stores `sessionId: null`; that is a valid
  /// answer and stays distinguishable from "nothing stored" via [decodeState].
  String? decode({required Object? raw, required String hostKey, String? fromKey}) =>
      decodeState(raw: raw, hostKey: hostKey, fromKey: fromKey).sessionId;

  /// Like [decode], but keeps "stored new chat" apart from "not stored".
  ///
  /// [fromKey] is the preferences key the value was read from. Passing it makes
  /// a cross-scope read impossible by construction: a value that came from
  /// another scope's key is refused even when its host matches.
  ({bool stored, String? sessionId}) decodeState({
    required Object? raw,
    required String hostKey,
    String? fromKey,
  }) {
    if (!dispatchAllowed) return (stored: false, sessionId: null);
    if (fromKey != null && fromKey != selectionKey) return (stored: false, sessionId: null);
    if (raw is! Map) return (stored: false, sessionId: null);
    if (raw['host'] != hostKey) return (stored: false, sessionId: null);
    final Object? id = raw['sessionId'];
    if (id != null && id is! String) return (stored: false, sessionId: null);
    return (stored: true, sessionId: id as String?);
  }

  /// What a lifecycle-side check can read without touching the controller.
  Map<String, Object?> report() => <String, Object?>{
        'policy': policy?.wire,
        'selectionKey': selectionKey,
        'dispatchAllowed': dispatchAllowed,
        'reason': reason,
      };
}

// Wiring, when the lifecycle policy becomes available on this side (three
// lines, none of them in the lifecycle tree):
//
//   final scope = DshSessionScope.resolve(policyWire: <authoritative policy>);
//   // in _restore():  read prefs.getString(scope.selectionKey!)
//   // in select():    write prefs.setString(scope.selectionKey!, jsonEncode(...))
//
// `select()` must also refuse when `!scope.dispatchAllowed`, and creation
// (`createSessionInWorkspace`) is only reached through a select, so the same
// guard covers both. The independent scope keeps `last_session_selection`, so
// nothing migrates and an older build still reads it.
