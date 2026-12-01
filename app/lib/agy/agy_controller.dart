// Antigravity (agy) session state: one local ACP session, the rows it produced,
// and exactly one pending permission answer.
//
// This controller owns no DSH session and no provider. It speaks only the typed
// methods in `agy_wire.dart`; the Kotlin host owns ACP.
library;

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show ToolStatus;
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/services.dart';

import 'agy_text.dart';
import 'agy_transcript.dart';
import 'agy_wire.dart';

enum AgyPhase { connecting, ready, busy, authRequired, unavailable, failed, stopped }

class AgyController extends ChangeNotifier {
  AgyController({required this.transport});

  final AgyTransport transport;

  final AgyTranscript transcript = AgyTranscript();

  AgyPhase _phase = AgyPhase.connecting;
  String? _sessionId;
  String? _error;
  String? _hint;
  AgyFailure? _failure;
  AgyPermissionEvent? _permission;
  Timer? _permissionTimer;
  StreamSubscription<AgyJson>? _events;
  int _generation = 0;
  int _seenSeq = -1;
  bool _opened = false;
  bool _closing = false;
  bool _disposed = false;
  Future<void>? _opening;
  bool _loadSessionAvailable = false;

  /// The session this page expects to find again. Leaving the page keeps the child (and its
  /// session) alive, so reopening must reattach to that same session instead of stopping it —
  /// the same rule Pi follows when its conversation outlives the screen.
  String? _preferredSessionId;

  /// The child's own stderr tail, as the host last reported it. This is why a page can say
  /// *why* agy is not running instead of drawing an empty screen.
  List<String> _stderrTail = const <String>[];
  int? _exitCode;
  int? _pid;

  List<String> get stderrTail => _stderrTail;
  int? get exitCode => _exitCode;
  int? get pid => _pid;

  /// Everything the engine card may show: no credential, no turn content.
  Future<AgyJson> diagnostics() async {
    try {
      return await transport.call('diagnostics');
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  /// Names the session a reopening page wants to continue, before [open].
  void preferSession(String? id) {
    if (id == null || id.isEmpty) return;
    _preferredSessionId = id;
    _sessionId = id;
  }

  AgyPhase get phase => _phase;
  String? get sessionId => _sessionId;
  String? get error => _error;
  String? get hint => _hint;
  AgyFailure? get failure => _failure;
  AgyPermissionEvent? get permission => _permission;
  bool get streaming => _phase == AgyPhase.busy;

  /// The agent advertised official `session/load` (host `caps.loadSession`).
  bool get canLoadSession => _loadSessionAvailable;

  bool get canSend => _phase == AgyPhase.ready && _sessionId != null;

  /// Starts listening and brings the session up. Safe to call once.
  Future<void> open() async {
    if (_opened) return;
    _opened = true;
    _events = transport.events.listen(_onEvent, onError: _onStreamError);
    _opening = refresh();
    await _opening;
  }

  /// caps → start → status → (newSession when the host has none). This is the
  /// manual retry after a login or a failure too: nothing is ever replayed.
  Future<void> refresh() async {
    if (_disposed || _closing) return;
    _setPhase(AgyPhase.connecting);
    _clearFailure();
    notifyListeners();
    try {
      final AgyJson capsJson = await transport.call('caps');
      _loadSessionAvailable = capsJson['loadSession'] == true;
      final AgyJson status = await transport.call('status');
      final AgyCallResult statusResult = AgyCallResult.from(status);
      if (!statusResult.ok) {
        _applyFailure(statusResult.error, AgyText.failedBody);
        return;
      }
      _adoptAgentCapabilities(status);
      _adoptRuntimeDetail(status);
      final String state = stringOf(status['state']) ?? '';
      if (state == 'auth_required' || status['authRequired'] == true) {
        _setPhase(AgyPhase.authRequired);
        notifyListeners();
        return;
      }
      _adoptStatus(state);
      if (state == 'running' && _preferredSessionId != null &&
          stringOf(status['sessionId']) == _preferredSessionId) {
        // Still our session: keep it, its turn and its history. Nothing is stopped and no
        // second session is created, so a page that came back finds its conversation.
        _sessionId = _preferredSessionId;
        _setPhase(AgyPhase.ready);
        notifyListeners();
        return;
      }
      if (state == 'running') {
        // A page that opens starts its own session: history is only shown by
        // an explicit `loadSession`, never adopted from whatever the host
        // still holds. A host that still holds one (a page that closed before
        // its stop landed) is stopped first, so this page starts its own —
        // otherwise the host refuses the new session with `agy_state` and the
        // page dead-ends on "agy 没能继续".
        await transport.call('stop');
      } else if (state == 'starting' || state == 'stopping') {
        _setPhase(AgyPhase.connecting);
        notifyListeners();
        return;
      }

      final AgyCallResult started = AgyCallResult.from(await transport.call('start'));
      if (!started.ok) {
        // A race with another attachment: the refusal means "already there",
        // so read the status it returned instead of failing the page.
        final String? code = started.error?.code;
        if (code == 'agy_busy' || code == 'agy_starting') {
          final AgyJson again = await transport.call('status');
          _adoptAgentCapabilities(again);
          final String againState = stringOf(again['state']) ?? '';
          _adoptStatus(againState);
          if (againState == 'running') await newSession();
          return;
        }
        _applyFailure(started.error, AgyText.failedBody);
        return;
      }
      final AgyJson after = await transport.call('status');
      final AgyCallResult afterResult = AgyCallResult.from(after);
      if (!afterResult.ok) {
        _applyFailure(afterResult.error, AgyText.failedBody);
        return;
      }
      _adoptAgentCapabilities(after);
      final String afterState = stringOf(after['state']) ?? '';
      _adoptStatus(afterState);
      await newSession();
    } on MissingPluginException {
      // No agy channel on this platform/build: say "unavailable", not "failed".
      _applyFailure(const AgyFailure(code: 'unavailable'), AgyText.unavailableBody);
    } on PlatformException catch (exception) {
      _applyFailure(
        AgyFailure(code: exception.code, message: exception.message, hint: exception.details?.toString()),
        AgyText.failedBody,
      );
    } catch (exception) {
      _applyFailure(AgyFailure(code: 'io', message: '$exception'), AgyText.failedBody);
    }
  }

  /// `status.agent` is the truth once a session has started: `caps` can only
  /// report what the host knew before one did, and a cold process knows no agent
  /// yet — so the capability is read here instead of needing a second open.
  void _adoptAgentCapabilities(AgyJson status) {
    if (_loadSessionAvailable) return;
    final AgyJson agent = asJsonOrEmpty(status['agent']);
    if (agent['loadSession'] == true) _loadSessionAvailable = true;
  }

  /// Keeps the host's own view of the child (pid, last exit code, stderr tail) so the page can
  /// repeat it verbatim when the session is not running.
  void _adoptRuntimeDetail(AgyJson status) {
    final Object? tail = status['stderrTail'];
    _stderrTail = tail is List ? tail.whereType<String>().toList(growable: false) : const <String>[];
    final Object? code = status['exitCode'];
    _exitCode = code is num ? code.toInt() : null;
    final Object? pid = status['pid'];
    _pid = pid is num ? pid.toInt() : null;
  }

  void _adoptStatus(String state) {
    switch (state) {
      case 'running':
        _setPhase(AgyPhase.ready);
      case 'starting' || 'stopping':
        _setPhase(AgyPhase.connecting);
      case 'stopped':
        _setPhase(AgyPhase.stopped);
        _sessionId = null;
    }
    if (state == 'running') {
      _error = null;
      _hint = null;
      _failure = null;
    }
    notifyListeners();
  }

  /// A brand-new session. The page's one explicit "new session" action; it
  /// never loads old history and never re-sends it.
  Future<bool> newSession({String? cwd}) async {
    if (_disposed || _closing) return false;
    _permission = null;
    _permissionTimer?.cancel();
    transcript.clear();
    _seenSeq = -1;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('newSession', <String, Object?>{if (cwd != null) 'cwd': cwd}),
      );
      if (!result.ok || result.sessionId == null || result.sessionId!.isEmpty) {
        _applyFailure(result.error, AgyText.failedBody);
        return false;
      }
      _sessionId = result.sessionId;
      _error = null;
      _hint = null;
      _failure = null;
      _setPhase(AgyPhase.ready);
      return true;
    } on PlatformException catch (exception) {
      _applyFailure(AgyFailure(code: exception.code, message: exception.message), AgyText.failedBody);
      return false;
    }
  }

  /// Resumes exactly one stored session the person picked, through the host's
  /// official `loadSession` (ACP `session/load`). Nothing is replayed into the
  /// prompt: the transcript comes only from the updates the agent sends.
  Future<bool> loadSession(String sessionId) async {
    final String id = sessionId.trim();
    if (_disposed || _closing || id.isEmpty || !_loadSessionAvailable) return false;
    _permission = null;
    _permissionTimer?.cancel();
    transcript.clear();
    _seenSeq = -1;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('loadSession', <String, Object?>{'sessionId': id}),
      );
      if (!result.ok || result.sessionId == null) {
        _applyFailure(result.error, AgyText.failedBody);
        return false;
      }
      _sessionId = result.sessionId;
      _setPhase(AgyPhase.ready);
      notifyListeners();
      return true;
    } on PlatformException catch (exception) {
      _applyFailure(AgyFailure(code: exception.code, message: exception.message), AgyText.failedBody);
      return false;
    }
  }

  /// Sends what the person typed straight to this session. No queue, no slash
  /// commands, no DSH prompt.
  ///
  /// [beginSend] is the page's path: it answers synchronously whether the text
  /// was accepted, so the composer only clears a draft that really went out.
  /// [send] keeps the same acceptance rule and returns the turn's outcome for
  /// tests and other callers.
  bool beginSend(String text) {
    final String? session = _acceptSend(text);
    if (session == null) return false;
    unawaited(_runPrompt(session, text.trim()));
    return true;
  }

  Future<bool> send(String text) {
    final String? session = _acceptSend(text);
    if (session == null) return Future<bool>.value(false);
    return _runPrompt(session, text.trim());
  }

  String? _acceptSend(String text) {
    if (_disposed || _closing) return null;
    final String trimmed = text.trim();
    final String? session = _sessionId;
    if (trimmed.isEmpty || session == null || _phase == AgyPhase.busy) return null;
    if (_phase != AgyPhase.ready) {
      transcript.addNotice('error', AgyText.notReady);
      notifyListeners();
      return null;
    }
    transcript.addUser(trimmed);
    _setPhase(AgyPhase.busy);
    _error = null;
    _hint = null;
    _failure = null;
    notifyListeners();
    return session;
  }

  Future<bool> _runPrompt(String session, String text) async {
    String? stopReason;
    bool accepted = true;
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('prompt', <String, Object?>{'sessionId': session, 'text': text}),
      );
      if (!result.ok) {
        accepted = false;
        transcript.addNotice('error', _failureText(result.error, AgyText.sendFailed));
        _error = _failureText(result.error, AgyText.sendFailed);
        _hint = result.error?.hint;
        if (result.error?.isAuth == true) {
          _setPhase(AgyPhase.authRequired);
          return false;
        }
      } else {
        stopReason = result.stopReason;
      }
    } on PlatformException catch (exception) {
      accepted = false;
      transcript.addNotice('error', _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.sendFailed));
      _error = _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.sendFailed);
      if (exception.code == 'agy_auth' || exception.code == 'auth_required') {
        _setPhase(AgyPhase.authRequired);
        return false;
      }
    } finally {
      transcript.finish(stopReason: stopReason);
      if (_phase == AgyPhase.busy) _setPhase(AgyPhase.ready);
      notifyListeners();
    }
    return accepted;
  }

  /// Stops the host process, then lets go of the event stream. The order is
  /// the point: the host's `stop` is owner-gated, so it must run while this
  /// page still owns the subscription, never after an unsubscribe.
  Future<void> shutdown() async {
    try {
      await transport.call('stop');
    } catch (_) {
      // Already stopped or the channel is gone: nothing left to do.
    }
  }

  /// Page close without ending the session (the way Pi leaves its conversation running):
  /// release this page's event subscription and channel, and never send `stop`. The child keeps
  /// its turn and its history, so reopening reattaches instead of starting a second session —
  /// which is exactly the `agy_state` refusal the old `close()` walked into.
  Future<void> detach() async {
    if (_closing || _disposed) return;
    _closing = true;
    try {
      final Future<void>? opening = _opening;
      if (opening != null) await opening;
    } catch (_) {
      // open() already mapped its failure; detaching still has to finish.
    }
    await _events?.cancel();
    await transport.dispose();
    _disposed = true;
    super.dispose();
  }

  /// Page close: wait for an in-flight `open`, stop orderly, then unsubscribe
  /// and dispose. [dispose] stays synchronous for callers that only own local
  /// state; the page uses this.
  Future<void> close() async {
    if (_closing || _disposed) return;
    _closing = true;
    try {
      final Future<void>? opening = _opening;
      if (opening != null) await opening;
    } catch (_) {
      // open() already mapped its failure; closing still has to finish.
    }
    await shutdown();
    await _events?.cancel();
    await transport.dispose();
    _disposed = true;
    super.dispose();
  }

  /// Stops the turn that is running. The prompt call comes back by itself.
  Future<void> cancel() async {
    final String? session = _sessionId;
    if (session == null) return;
    try {
      await transport.call('cancel', <String, Object?>{'sessionId': session});
    } on PlatformException catch (exception) {
      transcript.addNotice('error', _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.failedTitle));
      notifyListeners();
    }
  }

  /// Answers exactly one request with exactly one option id. `allow_always`
  /// never reaches this page: only [AgyPermissionEvent.allowOnce] and
  /// [AgyPermissionEvent.rejectOnce] are offered.
  Future<void> answer(String optionId) async {
    final AgyPermissionEvent? request = _permission;
    if (request == null || optionId.isEmpty) return;
    final bool oneTime = request.options.any(
      (AgyPermissionOption option) =>
          option.optionId == optionId &&
          (option.kind == AgyPermissionKind.allowOnce || option.kind == AgyPermissionKind.rejectOnce),
    );
    // Never relay an "always" option, even if a caller handed us its id.
    if (!oneTime) return;
    _permission = null;
    _permissionTimer?.cancel();
    if (request.toolCallId != null) transcript.markToolRunning(request.toolCallId!);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('answer', <String, Object?>{
          'requestId': request.requestId,
          'optionId': optionId,
          'generation': request.generation ?? _generation,
        }),
      );
      if (!result.ok) {
        // Not foreground / no longer the owner: the request is still the
        // person's to answer when the page is usable again.
        final String code = result.error?.code ?? '';
        // These are terminal for this request: the agent or the app already
        // dropped it, so re-showing the card would only invite a click that
        // can never succeed.
        if (_permissionTerminal(code)) {
          _permission = null;
          _permissionTimer?.cancel();
          transcript.addNotice('error', AgyText.permissionExpiredNotice);
        } else {
          _permission = request;
        }
        transcript.addNotice('error', _failureText(result.error, AgyText.failedTitle));
        notifyListeners();
      }
    } on PlatformException catch (exception) {
      if (_permissionTerminal(exception.code)) {
        _permission = null;
        transcript.addNotice('error', AgyText.permissionExpiredNotice);
      } else {
        _permission = request;
      }
      transcript.addNotice('error', _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.failedTitle));
      notifyListeners();
    }
  }

  void _onEvent(AgyJson json) {
    if (_disposed) return;
    final AgyEvent? event = AgyEvent.parse(json);
    if (event == null) return;
    final String? eventSession = event.sessionId;
    if (eventSession != null && _sessionId != null && eventSession != _sessionId) return;
    final int? generation = event.generation;
    if (generation != null) {
      if (_generation > 0 && generation < _generation) return;
      if (generation > _generation) _generation = generation;
    }
    final int? seq = event.seq;
    if (seq != null) {
      if (seq <= _seenSeq) return;
      _seenSeq = seq;
    }
    switch (event) {
      case AgyStateEvent(:final String state):
        switch (state) {
          case 'starting' || 'connecting':
            _setPhase(AgyPhase.connecting);
          case 'ready' || 'idle' || 'running':
            if (_phase != AgyPhase.busy) _setPhase(AgyPhase.ready);
          case 'busy' || 'working':
            _setPhase(AgyPhase.busy);
          case 'auth_required':
            _setPhase(AgyPhase.authRequired);
          case 'stopped' || 'closed' || 'offline':
            _setPhase(AgyPhase.stopped);
          case 'error' || 'failed':
            _setPhase(AgyPhase.failed);
        }
        notifyListeners();
      case AgyUpdateEvent(:final AgyUpdate update):
        _applyUpdate(update);
        notifyListeners();
      case AgyPermissionExpiredEvent expired:
        // The host repeats the id the card was created with, so this notice is
        // about the card that is on screen or about one that is already gone: a
        // notice for any other request must not clear the card a person is
        // looking at, and its own timer stays armed.
        if (_permission?.requestId != expired.requestId) return;
        _terminatePermission(notice: AgyText.permissionExpiredNotice);
        notifyListeners();
      case AgyPermissionEvent permission:
        _permission = permission;
        if (permission.toolCallId != null) transcript.markToolAwaiting(permission.toolCallId!);
        _armExpiry(permission);
        notifyListeners();
      case AgyErrorEvent(:final AgyFailure failure):
        _error = _failureText(failure, AgyText.failedTitle);
        _hint = failure.hint;
        if (failure.isAuth) {
          _setPhase(AgyPhase.authRequired);
        } else {
          transcript.addNotice('error', _failureText(failure, AgyText.failedTitle));
          if (_phase != AgyPhase.busy) _setPhase(AgyPhase.failed);
        }
        notifyListeners();
    }
  }

  void _applyUpdate(AgyUpdate update) {
    switch (update) {
      case AgyTextUpdate(:final String text):
        transcript.appendText(text);
      case AgyThinkingUpdate(:final String text):
        transcript.appendThinking(text);
      case final AgyToolCallUpdate tool:
        transcript.upsertTool(
          callId: tool.toolCallId,
          name: tool.title,
          arguments: tool.rawInput,
          output: tool.rawOutput,
          status: _toolStatus(tool.status),
        );
    }
  }

  static ToolStatus? _toolStatus(String? raw) => switch (raw) {
    'pending' || 'in_progress' || 'running' => ToolStatus.running,
    'completed' || 'success' || 'succeeded' => ToolStatus.succeeded,
    'failed' || 'error' => ToolStatus.failed,
    'cancelled' || 'canceled' => ToolStatus.cancelled,
    _ => null,
  };

  void _armExpiry(AgyPermissionEvent request) {
    _permissionTimer?.cancel();
    final int? deadline = request.expiresAtMs;
    if (deadline == null) return;
    final int remaining = deadline - DateTime.now().millisecondsSinceEpoch;
    if (remaining <= 0) {
      _terminatePermission(notice: AgyText.permissionExpiredNotice);
      return;
    }
    _permissionTimer = Timer(Duration(milliseconds: remaining), () {
      if (!_disposed) _terminatePermission(notice: AgyText.permissionExpiredNotice);
    });
  }

  /// Removes the one pending card. The answer never gets retried by itself.
  void _terminatePermission({String? notice}) {
    if (_permission == null) return;
    _permission = null;
    _permissionTimer?.cancel();
    if (notice != null) transcript.addNotice('error', notice);
    notifyListeners();
  }

  /// Lifecycle: a card nobody can see must not survive into the background.
  void dropPendingPermission() => _terminatePermission(notice: AgyText.permissionDropped);

  /// Withdraws the card **and tells the agent**, for a surface that is going away.
  ///
  /// The answer carries a null option id, which the host maps to its local cancel: the request is
  /// cancelled on the wire and nobody has approved anything. Dropping the card here alone would
  /// leave the agent waiting on a prompt that is no longer on any screen.
  void cancelPendingPermission() {
    final AgyPermissionEvent? request = _permission;
    _terminatePermission(notice: AgyText.permissionDropped);
    if (request == null) return;
    unawaited(
      transport
          .call('answer', <String, Object?>{
            'requestId': request.requestId,
            'optionId': null,
            'generation': request.generation ?? _generation,
          })
          .catchError((Object _) => <String, Object?>{}),
    );
  }

  static bool _permissionTerminal(String code) =>
      code == 'agy_permission_stale' ||
      code == 'agy_permission_unknown_option' ||
      code == 'agy_permission_always_refused' ||
      code == 'agy_not_foreground';

  void _onStreamError(Object error) {
    if (_disposed) return;
    _applyFailure(AgyFailure(code: 'io', message: '$error'), AgyText.failedBody);
    notifyListeners();
  }

  void _setPhase(AgyPhase next) {
    if (_phase == next) return;
    _phase = next;
  }

  void _clearFailure() {
    _failure = null;
    _error = null;
    _hint = null;
  }

  void _applyFailure(AgyFailure? failure, String fallback) {
    _failure = failure;
    _error = _failureText(failure, fallback);
    _hint = failure?.hint;
    if (failure?.isAuth == true) {
      _setPhase(AgyPhase.authRequired);
    } else if (failure?.code == 'unavailable' ||
        failure?.code == 'binary_missing' ||
        failure?.code == 'agy_not_installed' ||
        failure?.code == 'agy_rootfs_unavailable') {
      _setPhase(AgyPhase.unavailable);
    } else {
      _setPhase(AgyPhase.failed);
    }
    notifyListeners();
  }

  String _failureText(AgyFailure? failure, String fallback) {
    final String? message = failure?.message?.trim();
    return message == null || message.isEmpty ? fallback : message;
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _permissionTimer?.cancel();
    unawaited(_events?.cancel());
    unawaited(transport.dispose());
    super.dispose();
  }
}
