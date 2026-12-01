// The agy permission queue: every `session/request_permission` the agent is still
// waiting on, kept under its own ACP request id and handed back in arrival order.
//
// ACP never promised one prompt at a time, and the host does not assume it either:
// `AgyAcpClient` keeps each request in its own `pendingPermissions` entry with its
// own scheduled expiry, and publishes each one with the opaque id an answer has to
// name (`"<host generation>:<client generation>:<request id>"`). A page that held a
// single `AgyPermissionEvent` field could only ever show the last request it was
// handed — the others stayed pending inside the agent, invisible, until their own
// deadline cancelled them, and the visible card carried no id that could have
// answered a different one.
//
// This file is the pure half of the fix: no timer, no transport, no Flutter. The
// controller arms one timer for the earliest deadline and owns the notices; the view
// reads [AgyPermissionQueue.pending] and draws the count.
library;

import 'agy_wire.dart';

/// One pending request, with the number that fixes its place in the queue.
///
/// [arrival] is why this is not just a map keyed by id: an answer that fails for a
/// reason the person can still act on (the app left the foreground, say) puts the
/// request back where it was, instead of moving it to the end and silently reordering
/// the cards under their eyes.
class AgyPendingPermission {
  const AgyPendingPermission({required this.request, required this.arrival});

  final AgyPermissionEvent request;

  /// Arrival order, monotonically increasing within one queue.
  final int arrival;

  String get requestId => request.requestId;

  /// The deadline the host published for this request, in epoch milliseconds.
  int? get expiresAtMs => request.expiresAtMs;

  /// True once this request's own deadline has passed, so no key may be offered.
  bool expiredAt(DateTime now) => request.expiredAt(now);
}

/// The pending permission requests, keyed by request id and ordered by arrival.
///
/// Nothing here answers anything: adding a request only makes it visible, and
/// removing one is the caller's decision (an answer, an expiry, or a lifecycle that
/// takes the surface away). Nothing is granted on its own, and no request is ever
/// dropped silently: every removal is returned so the controller can say what
/// happened.
class AgyPermissionQueue {
  AgyPermissionQueue({int Function()? clockMs}) : _nowMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _nowMs;
  final Map<String, AgyPendingPermission> _byId = <String, AgyPendingPermission>{};
  int _nextArrival = 0;

  int get length => _byId.length;

  bool get isEmpty => _byId.isEmpty;

  bool get isNotEmpty => _byId.isNotEmpty;

  /// The entry for [requestId], or null when it is not pending any more.
  AgyPendingPermission? entry(String requestId) => _byId[requestId];

  /// Queues [request] and returns its entry.
  ///
  /// Null means "there is no card to draw": an empty request id could never be
  /// answered (the host checks the id it minted), and a deadline already past must
  /// not become a clickable key. Both are dropped here rather than shown and then
  /// refused.
  ///
  /// The same id again is the same request — it keeps its place and takes the newer
  /// copy, so a re-announcement cannot reorder the queue.
  AgyPendingPermission? add(AgyPermissionEvent request) {
    final String id = request.requestId.trim();
    if (id.isEmpty) return null;
    final AgyPendingPermission? known = _byId[id];
    if (known != null) {
      if (_expired(request)) {
        _byId.remove(id);
        return null;
      }
      final AgyPendingPermission updated = AgyPendingPermission(request: request, arrival: known.arrival);
      _byId[id] = updated;
      return updated;
    }
    if (_expired(request)) return null;
    final AgyPendingPermission entry = AgyPendingPermission(request: request, arrival: _nextArrival++);
    _byId[id] = entry;
    return entry;
  }

  /// Puts back an entry whose answer was refused for a reason the person can fix.
  ///
  /// Its own [AgyPendingPermission.arrival] is kept, and the counter is lifted above
  /// it, so a request added afterwards is still last.
  void restore(AgyPendingPermission entry) {
    if (entry.requestId.trim().isEmpty) return;
    _byId[entry.requestId] = entry;
    if (entry.arrival >= _nextArrival) _nextArrival = entry.arrival + 1;
  }

  AgyPendingPermission? remove(String requestId) => _byId.remove(requestId);

  /// Removes the named requests that are still here, oldest first.
  List<AgyPendingPermission> removeAll(Iterable<String> requestIds) {
    final List<AgyPendingPermission> gone = <AgyPendingPermission>[];
    for (final String id in requestIds) {
      final AgyPendingPermission? entry = _byId.remove(id);
      if (entry != null) gone.add(entry);
    }
    gone.sort(_byArrival);
    return gone;
  }

  /// Empties the queue and returns everything that was in it, oldest first.
  List<AgyPendingPermission> clear() {
    final List<AgyPendingPermission> gone = entries;
    _byId.clear();
    return gone;
  }

  /// Every pending request, oldest first, as the agent's own events.
  List<AgyPermissionEvent> get pending =>
      List<AgyPermissionEvent>.unmodifiable(entries.map((AgyPendingPermission entry) => entry.request));

  /// Every pending entry, oldest first (arrival order, so a restored entry is where
  /// the person last saw it).
  List<AgyPendingPermission> get entries => List<AgyPendingPermission>.unmodifiable(_ordered());

  /// The request that has been waiting longest — the one a legacy single-card caller
  /// would have been showing.
  AgyPermissionEvent? get oldest {
    final List<AgyPendingPermission> list = _ordered();
    return list.isEmpty ? null : list.first.request;
  }

  /// Removes the entries whose own deadline has passed, oldest first, and returns
  /// them so the caller can report each one.
  List<AgyPendingPermission> pruneExpired() {
    final List<AgyPendingPermission> gone = <AgyPendingPermission>[];
    for (final AgyPendingPermission entry in _ordered()) {
      if (_expired(entry.request)) {
        _byId.remove(entry.requestId);
        gone.add(entry);
      }
    }
    return gone;
  }

  /// The earliest deadline still ahead, in epoch milliseconds; null when no pending
  /// request has one. One timer for the queue is enough because this is a minimum:
  /// when it fires, [pruneExpired] removes whatever is due and the caller re-arms.
  int? get nextDeadlineMs {
    int? next;
    for (final AgyPendingPermission entry in _byId.values) {
      final int? deadline = entry.expiresAtMs;
      if (deadline == null) continue;
      if (next == null || deadline < next) next = deadline;
    }
    return next;
  }

  /// How long [requestId] has left, in milliseconds; null when it is gone or the host
  /// published no deadline for it.
  int? remainingMs(String requestId) {
    final int? deadline = _byId[requestId]?.expiresAtMs;
    return deadline == null ? null : deadline - _nowMs();
  }

  List<AgyPendingPermission> _ordered() => _byId.values.toList()..sort(_byArrival);

  static int _byArrival(AgyPendingPermission a, AgyPendingPermission b) => a.arrival.compareTo(b.arrival);

  bool _expired(AgyPermissionEvent request) {
    final int? deadline = request.expiresAtMs;
    return deadline != null && _nowMs() >= deadline;
  }
}

/// What the agent says it wants to do, as one bounded line.
///
/// The words are the agent's own (`toolCall.title`), so they are data, never
/// instructions: whitespace is collapsed, the line is clamped, and nothing this app
/// made up is joined onto them.
String agyPermissionAction(AgyPermissionEvent request, {int max = 48}) =>
    _oneLine(request.toolName, max: max, fallback: 'tool');

/// What it wants to do it to, as one bounded line; null when the host sent nothing
/// beyond the action itself (repeating the action would say nothing twice).
String? agyPermissionTarget(AgyPermissionEvent request, {int max = 64}) {
  final String? detail = _oneLineOrNull(request.detail, max: max);
  if (detail == null) return null;
  final String action = agyPermissionAction(request);
  return detail.toLowerCase() == action.toLowerCase() ? null : detail;
}

String _oneLine(String raw, {required int max, required String fallback}) => _oneLineOrNull(raw, max: max) ?? fallback;

String? _oneLineOrNull(String? raw, {required int max}) {
  if (raw == null) return null;
  final String collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return null;
  if (collapsed.runes.length <= max) return collapsed;
  // Clamp by runes and mark the cut, so a long title cannot push the countdown off
  // the one line the notice has.
  return '${String.fromCharCodes(collapsed.runes.take(max - 1))}…';
}
