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

/// What a model picker may honestly say about the live session.
///
/// Derived only from the session's own ACP `configOptions`; there is no fallback list, no cached
/// catalog and no second source. [reason] on [AgyController.modelReason] names the actual case.
enum AgyModelPhase {
  /// No session answer yet (or a set is in flight): the picker shows a spinner, not a choice.
  loading,

  /// The session advertised a `model` select with at least one value.
  ready,

  /// The session answered without a usable model selector — the picker says so and offers nothing.
  unavailable,

  /// The last switch was refused or failed. The previous value is still in force.
  failed,
}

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

  /// Bumped by every lifecycle act (start, stop, attach-read). A status answer that comes back after
  /// a newer act is **dropped**, so a slow read can never overwrite what a start or a stop just did.
  int _op = 0;

  /// True from the moment a prompt is accepted until its **call** returns.
  ///
  /// A view switch or a status read must never take the page out of `busy` while the page owns a
  /// turn: the turn owns the page.
  bool _turnInFlight = false;

  /// The page's own turn token: bumped by every accepted prompt.
  ///
  /// A settle, a stop answer or a host event is applied only to the turn it belongs to, so a late
  /// answer to an old turn can never end the one on screen.
  int _turnToken = 0;

  /// A turn owns the page from the moment a prompt is accepted until it has **settled**.
  ///
  /// Not the same thing as [_turnInFlight]: a prompt that ran past the host's turn window is
  /// still the agent's turn — it may be generating right now — so the page stays `busy` with a stop
  /// key instead of claiming 「就绪」 and letting a second prompt overlap the first. A turn is also
  /// adopted from `status.turn` when this page attaches to a host that is already mid-turn.
  bool _turnOpen = false;

  /// The person asked to stop (or the host's window expired and the page asked for it) and the
  /// agent has not settled yet.
  ///
  /// Set immediately, before the `cancel` call: the key must answer the finger, not the wire. It is
  /// cleared only by a settle — a `cancel` answer is not the end of a turn.
  bool _stopping = false;

  /// The bounded wait is over and the turn is still not settled: the agent ignored the stop, and
  /// the page stops pretending it can wait it out. Nothing has been killed — this only offers the
  /// person the explicit 「停止 agy」.
  bool _stopEscalated = false;

  /// The one stop this turn gets. A turn never puts two `session/cancel` on the wire.
  bool _cancelSent = false;

  /// The host's id for the turn this page is watching, as `turn` events and `status.turnId` gave
  /// it. A settle that names another id is a stale one and is dropped.
  int? _hostTurnId;

  Timer? _stopTimer;
  bool _opened = false;
  bool _closing = false;
  bool _disposed = false;
  Future<void>? _opening;
  bool _loadSessionAvailable = false;

  /// The agent said it accepts image blocks in a prompt (`caps.promptImages` / `status.agent`).
  ///
  /// Read from the agent's own answer, never assumed; it only ever goes false → true, because a
  /// capability that was claimed once cannot be un-claimed by a later, less detailed status read.
  bool _promptImages = false;

  /// The live session's own selectors (ACP `configOptions`), as the last answer carried them.
  ///
  /// Empty until the session answers. Nothing is remembered across sessions: `newSession` /
  /// `loadSession` clear this before they call, and only the answer that comes back repopulates it.
  List<AgyConfigOption> _configOptions = const <AgyConfigOption>[];

  /// True only when a session answer **carried** the `configOptions` field. Distinguishes "the
  /// agent advertised nothing" (unavailable + reason) from "we have not asked yet" (loading).
  bool _configAnswered = false;

  /// A `setConfigOption` call is in flight for the current selection.
  bool _modelSwitching = false;

  /// Why the last switch did not happen, in the agent's own words when it gave any.
  String? _modelError;

  /// What the last `session/load` replay actually brought back, for the drawer and the page.
  int _replayCount = 0;
  int _replayDropped = 0;

  /// The session this page expects to find again. Leaving the page keeps the child (and its
  /// session) alive, so reopening must reattach to that same session instead of stopping it —
  /// the same rule Pi follows when its conversation outlives the screen.
  String? _preferredSessionId;

  /// What the host knows about the child that is **not** the conversation.
  ///
  /// Bounded and content-free on purpose: the host digests the child's stderr into a fixed
  /// vocabulary of layers (proot / loader / exec / auth / network / disk / signal / unknown) with
  /// counts and never sends a raw line — an error line may quote a prompt or a credential — and it
  /// never sends the raw argv either.
  int _stderrLines = 0;
  Map<String, int> _stderrKinds = const <String, int>{};
  String? _lastStderrKind;
  int? _exitCode;
  int? _pid;
  int? _diedAtMs;
  String? _stopReason;

  /// The host's **child**, as the stop key sees it.
  ///
  /// Deliberately not the page's [AgyPhase]: a session that fails to open leaves the child up, and a
  /// page that says `failed` must still be able to stop the process it started. Only the host knows
  /// whether a child exists, so every `status` answer updates this and nothing else does.
  bool _processUp = false;

  /// The child is up but this page's session did not open. While set, the page must not claim
  /// 「就绪」: there is no session to send to, and a retry has to open one instead of starting a
  /// second child the host would refuse.
  bool _sessionFailed = false;

  int get stderrLines => _stderrLines;
  Map<String, int> get stderrKinds => _stderrKinds;
  String? get lastStderrKind => _lastStderrKind;
  int? get exitCode => _exitCode;
  int? get pid => _pid;
  int? get diedAtMs => _diedAtMs;
  String? get stopReason => _stopReason;

  /// The child is up: the control for it is 「停止」, never 「启动」.
  ///
  /// The truth here is the host's process, not the page's phase: a `failed` session (the child
  /// answered nothing, refused, or timed out) still leaves a process to end, and a stop key that
  /// disappears exactly then is the bug this getter exists to prevent.
  bool get running => _processUp;

  /// The child is up, but the session did not open. The row says so, keeps 停止 reachable, and
  /// offers a retry that opens a session instead of starting a second child.
  bool get sessionFailed => _sessionFailed;

  /// What the host last said about the child (as opposed to what the page believes).
  bool get processUp => _processUp;

  /// A status read or a start is in flight: neither 「启动」 nor 「停止」 is offered yet.
  bool get starting => _phase == AgyPhase.connecting;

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

  /// A turn owns the page right now — including one whose prompt call already returned because the
  /// host's turn window closed. See [stopEscalated] for the escape hatch.
  bool get turnOpen => _turnOpen;

  /// The stop was asked for and the agent has not settled yet: the stop key spins, the composer
  /// stays shut, and the page keeps its `busy` face.
  bool get stopping => _stopping;

  /// The agent ignored the stop past the bounded wait. Nothing is killed automatically: the only
  /// thing left is the person's own process stop.
  bool get stopEscalated => _stopEscalated;

  /// How long a requested stop may go unanswered before the page offers the process stop.
  ///
  /// Longer than the host's own acknowledgement window (`CANCEL_ACK_TIMEOUT_MS`), so the host's
  /// `stuck` event normally arrives first and this timer is only the fallback for a lost event.
  static const Duration stopGrace = Duration(seconds: 25);

  /// The agent advertised official `session/load` (host `caps.loadSession`).
  bool get canLoadSession => _loadSessionAvailable;

  bool get canSend => _phase == AgyPhase.ready && _sessionId != null;

  // ── the session's own selectors (the model picker) ──────────────────────────
  //
  // Everything below is read from the live session's ACP `configOptions` and nowhere else. There is
  // no built-in list of models, no provider, no relay: a session that advertises no model selector
  // gets an honest "不可选" with the reason, never a picker this app made up.

  /// The session's `model` selector (ACP `category: "model"`, else the option with `id: "model"`).
  AgyConfigOption? get modelOption {
    for (final AgyConfigOption option in _configOptions) {
      if (option.category == 'model') return option;
    }
    for (final AgyConfigOption option in _configOptions) {
      if (option.id == 'model') return option;
    }
    return null;
  }

  /// The choices the **session** advertised, in the agent's own order.
  List<AgyConfigValue> get modelChoices => modelOption?.options ?? const <AgyConfigValue>[];

  /// The live value the agent reports. Null when it advertised nothing we can read — the picker
  /// then shows 「未提供」 rather than naming a model that may not be in use.
  String? get selectedModelId => modelOption?.currentValue;

  /// The label for [selectedModelId] when the agent listed it; null when it did not.
  String? get selectedModelName => modelOption?.currentName;

  /// The agent accepts images in a prompt: the one flag a composer may gate its picker on.
  bool get canPromptImages => _promptImages;

  /// How many history steps the last `session/load` replayed into [transcript].
  int get replayCount => _replayCount;

  /// How many replayed steps did not fit the bound: the page says "only the recent part".
  int get replayDropped => _replayDropped;

  /// Some of what the agent replayed was dropped by the size bound.
  ///
  /// Not the inverse of "the history is complete": an agent may replay less than it has, and this
  /// flag says only that nothing had to be thrown away on the way in.
  bool get replayTruncated => _replayDropped > 0;

  bool get modelSwitching => _modelSwitching;

  /// Why the last switch did not happen (the agent's own message when it sent one).
  String? get modelError => _modelError;

  /// The one state the picker renders. See [AgyModelPhase].
  AgyModelPhase get modelPhase {
    if (_modelSwitching) return _modelPhaseBase == AgyModelPhase.failed
        ? AgyModelPhase.failed
        : AgyModelPhase.loading;
    return _modelPhaseBase;
  }

  AgyModelPhase get _modelPhaseBase {
    if (_modelError != null) return AgyModelPhase.failed;
    if (_sessionId == null) return AgyModelPhase.unavailable;
    if (!_configAnswered) return AgyModelPhase.loading;
    final AgyConfigOption? option = modelOption;
    if (option == null) return AgyModelPhase.unavailable;
    if (option.currentValue == null || option.currentValue!.isEmpty) return AgyModelPhase.unavailable;
    return AgyModelPhase.ready;
  }

  /// One sentence for why there is nothing to choose, from the actual state.
  String? get modelReason {
    if (_modelError != null) return _modelError;
    if (_sessionId == null) return AgyText.modelReasonNoSession;
    if (!_configAnswered) return AgyText.modelReasonLoading;
    final AgyConfigOption? option = modelOption;
    if (option == null) return AgyText.modelReasonNotAdvertised;
    if (option.currentValue == null || option.currentValue!.isEmpty) {
      return AgyText.modelReasonNoCurrentValue;
    }
    return null;
  }

  /// True when the session may be replaced: no turn is running and nothing is being opened.
  ///
  /// [newSession] and [loadSession] both consult it, so any entry point — the page, the session
  /// sheet, a drawer — gets the same refusal instead of a cleared transcript mid-answer.
  bool get canSwitchSession =>
      !_disposed && !_closing && !_turnOpen && !_turnInFlight && _phase != AgyPhase.busy;

  /// The selection the person can make right now.
  bool get canSelectModel =>
      !_disposed &&
      !_closing &&
      !_modelSwitching &&
      _sessionId != null &&
      modelPhase == AgyModelPhase.ready &&
      modelChoices.isNotEmpty;

  /// Attaches to the host: subscribes to its events and adopts the state it already has.
  ///
  /// It never starts anything. Entering the page is a view change, not an engine action — Pi's rule:
  /// the person starts the engine and the page only shows it. A host that is already running is
  /// attached to, with the session it holds and the turn in flight; a host that is not running stays
  /// stopped, and the page shows its history and the start control.
  Future<void> open() async {
    if (_opened) return;
    _opened = true;
    _ensureSubscribed();
    _opening = syncStatus();
    await _opening;
  }

  /// Claims the host's event stream, which is also this entry's **ownership** of the session.
  ///
  /// The host only lets the owner start, stop or open a session (`agy_not_owner` otherwise), so an
  /// act that comes before any page was opened — the engine row's 启动 / 停止 — must claim the
  /// subscription first. Without this, that stop is refused and the button looks like it did
  /// nothing: the child keeps running while the row says otherwise.
  void _ensureSubscribed() {
    if (_disposed) return;
    _events ??= transport.events.listen(_onEvent, onError: _onStreamError);
  }

  /// Reads caps and status, and adopts them. No start, no stop, no session, no prompt.
  ///
  /// The engine page's row and the chat page's card both use this: it is the only way to learn what
  /// the host is doing without changing it.
  Future<void> syncStatus() async {
    if (_disposed || _closing) return;
    // A **read takes the token it finds**; it never mints one. Minting here used to let a passing
    // status read cancel a start that was still inside a PRoot spawn or handshake — the child came
    // up, the continuation was dropped as stale, and `newSession` was never sent: exactly the
    // "running, no session, no stderr" state. A newer act still wins: the token stops matching.
    final int op = _op;
    // A read is not an act: while a turn streams the page keeps its `busy` face (and its stop key)
    // instead of being turned into 「正在启动」 by a passing status check.
    if (!_busyTurn) {
      _setPhase(AgyPhase.connecting);
      // A session-stage failure is this page's own state, not a passing read's to erase: the host
      // will still answer `running`, and dropping it here would let the next status read claim
      // 「就绪」 for a page that has no session.
      if (!_sessionFailed) _clearFailure();
      notifyListeners();
    }
    try {
      final AgyJson capsJson = await transport.call('caps');
      if (_staleOp(op)) return;
      _loadSessionAvailable = capsJson['loadSession'] == true;
      if (capsJson['promptImages'] == true) _promptImages = true;
      final AgyJson status = await transport.call('status');
      if (_staleOp(op)) return;
      _adoptStatusJson(status);
    } on MissingPluginException {
      if (_staleOp(op)) return;
      _applyFailure(const AgyFailure(code: 'unavailable'), AgyText.unavailableBody);
    } on PlatformException catch (exception) {
      if (_staleOp(op)) return;
      _applyFailure(
        AgyFailure(code: exception.code, message: exception.message, hint: exception.details?.toString()),
        AgyText.failedBody,
      );
    } catch (exception) {
      if (_staleOp(op)) return;
      _applyFailure(AgyFailure(code: 'io', message: '$exception'), AgyText.failedBody);
    }
  }

  /// Adopts one `status` answer: the host's state, the session it holds, and the child's detail.
  void _adoptStatusJson(AgyJson status) {
    final AgyCallResult result = AgyCallResult.from(status);
    if (!result.ok) {
      _applyFailure(result.error, AgyText.failedBody);
      return;
    }
    _adoptAgentCapabilities(status);
    _adoptRuntimeDetail(status);
    // The source of truth on attach: a page that opens onto a host mid-turn learns it from the
    // host, not from a guess. `turn` is the same value a later `turn` event carries.
    _adoptHostTurn(stringOf(status['turn']), intOf(status['turnId']));
    final String state = stringOf(status['state']) ?? '';
    _adoptProcessState(state);
    if (_busyTurn && state != 'failed' && state != 'stopped') {
      // The turn owns the page: adopt what the host holds (a session that appears, a failure that
      // clears) and leave the phase `busy`, whose stop key ends the turn.
      final String? liveSession = stringOf(status['sessionId']);
      if (state == 'running' && liveSession != null && liveSession.isNotEmpty) _sessionId = liveSession;
      if (state == 'running') _failure = null;
      notifyListeners();
      return;
    }
    if (state == 'auth_required' || status['authRequired'] == true) {
      _setPhase(AgyPhase.authRequired);
      notifyListeners();
      return;
    }
    if (state == 'running') {
      // Attached, not started: the host keeps its session and this page continues it. A running
      // child is never stopped here just because the page that comes back knows another session.
      final String? hostSession = stringOf(status['sessionId']);
      if (hostSession != null && hostSession.isNotEmpty) {
        _sessionId = hostSession;
        _sessionFailed = false;
      } else if (_sessionFailed) {
        // The child is up, but this page still has no session: 「就绪」 would be a claim it cannot
        // honour (nothing to send to). Keep the failure — and its native code — on screen, with
        // 停止 and 重试 both reachable.
        _setPhase(AgyPhase.failed);
        notifyListeners();
        return;
      } else if (_sessionId == null) {
        // A fresh attach (a page that opened while agy was already running) with no session of its
        // own and nothing failed yet. `ready` here was the false-「就绪」: the header claimed the
        // page could be used, the composer stayed shut because there is no session to send to, and
        // no key said what to do. State the missing half instead — the child stays, `running`
        // stays true (停止 is live), and 重试 opens a session without starting a second child.
        //
        // Only a page that has no session can be missing one: a status answer that merely omits
        // `sessionId` (a cold host, a bounded reply) must not drop the session this page holds. The
        // `running` + `sessionId` contract above is what the lifecycle tests pin.
        _applyNoSession();
        return;
      }
      _error = null;
      _hint = null;
      _failure = null;
      _setPhase(AgyPhase.ready);
      notifyListeners();
      return;
    }
    _adoptStatus(state);
  }

  /// The host is the only source for "is there a process". A phase is this page's opinion about
  /// what it can do, so a failed session must never be able to make a live child look stopped.
  void _adoptProcessState(String state) {
    switch (state) {
      case 'running' || 'stopping':
        _processUp = true;
      case 'stopped' || 'starting' || 'failed':
        _processUp = false;
    }
  }

  /// Starts agy — the person's explicit action, never something a page does on its own.
  ///
  /// After the host is up it reattaches to the local conversation when the agent advertises official
  /// `session/load` (so starting again shows the same history), and creates one new session
  /// otherwise. Nothing is replayed into a prompt either way.
  Future<void> start() async {
    if (_disposed || _closing) return;
    final int op = _beginOp();
    _setPhase(AgyPhase.connecting);
    _clearFailure();
    _sessionFailed = false;
    _exitCode = null;
    _diedAtMs = null;
    _stopReason = null;
    notifyListeners();
    try {
      // Acting needs ownership: the host only lets its event owner start, stop or open a session.
      _ensureSubscribed();
      if (_staleOp(op)) return;
      if (_processUp) {
        // The child is already up. A second `start` would only be refused as "already there" and
        // would prove nothing; retry the half that failed — the session — on the host's own state.
        final AgyJson status = await transport.call('status');
        if (_staleOp(op)) return;
        await _sessionStage(op, status);
        return;
      }
      final AgyCallResult started = AgyCallResult.from(await transport.call('start'));
      // A stop (or a newer start) took the page over while this one was in flight: its answer is
      // about a child the person already ended, and it must not be resurrected here.
      if (_staleOp(op)) return;
      if (!started.ok) {
        // A race with another attachment: the refusal means "already there", so adopt the status it
        // returned instead of failing the page — and finish the half a refusal cannot express: a
        // child that is up with no session still needs one (`agy_busy` must not be a dead end).
        final String? code = started.error?.code;
        if (code == 'agy_busy' || code == 'agy_starting') {
          final AgyJson again = await transport.call('status');
          if (_staleOp(op)) return;
          await _sessionStage(op, again);
          return;
        }
        _applyFailure(started.error, AgyText.failedBody);
        return;
      }
      final AgyJson after = await transport.call('status');
      if (_staleOp(op)) return;
      await _sessionStage(op, after);
    } on MissingPluginException {
      // No agy channel on this platform/build: say "unavailable", not "failed".
      if (_staleOp(op)) return;
      _applyFailure(const AgyFailure(code: 'unavailable'), AgyText.unavailableBody);
    } on PlatformException catch (exception) {
      if (_staleOp(op)) return;
      _applyFailure(
        AgyFailure(code: exception.code, message: exception.message, hint: exception.details?.toString()),
        AgyText.failedBody,
      );
    } catch (exception) {
      if (_staleOp(op)) return;
      _applyFailure(AgyFailure(code: 'io', message: '$exception'), AgyText.failedBody);
    }
  }

  /// The half of a start that is not the child: adopt the status, attach to a session another
  /// surface opened, resume this page's preferred one, or create a new one.
  ///
  /// It never spawns a child, which is what makes it the right retry after a **session** failure:
  /// there is a process to talk to, there is just no session yet.
  Future<void> _sessionStage(int op, AgyJson status) async {
    final AgyCallResult after = AgyCallResult.from(status);
    if (!after.ok) {
      _applyFailure(after.error, AgyText.failedBody);
      return;
    }
    _adoptRuntimeDetail(status);
    _adoptAgentCapabilities(status);
    final String state = stringOf(status['state']) ?? '';
    _adoptProcessState(state);
    if (state != 'running') {
      _adoptStatus(state);
      return;
    }
    // A session that already exists belongs to whoever opened it: attaching is the only correct
    // answer. Creating a second one here would silently replace another surface's conversation.
    final String? liveSession = stringOf(status['sessionId']);
    if (liveSession != null && liveSession.isNotEmpty) {
      _sessionId = liveSession;
      _sessionFailed = false;
      _error = null;
      _hint = null;
      _failure = null;
      _setPhase(AgyPhase.ready);
      notifyListeners();
      return;
    }
    // No `ready` before the session exists: `newSession` below is what makes the page usable,
    // and it keeps the phase `connecting` until it answers (or fails, with its own stage text).
    final String? preferred = _preferredSessionId;
    if (preferred != null && _loadSessionAvailable) {
      if (await loadSession(preferred)) return;
      if (_staleOp(op)) return;
    }
    await newSession();
  }

  /// The explicit retry a card or a page offers: the very same act as [start], which starts the
  /// child when there is none and re-opens the session when there is one.
  Future<void> refresh() => start();

  /// One quiet status read after the host said the child is gone: it names the exit code.
  Future<void> _adoptFailureDetail() async {
    try {
      final AgyJson status = await transport.call('status');
      if (_disposed) return;
      _adoptRuntimeDetail(status);
      _error = _deathText();
      _setPhase(AgyPhase.failed);
      notifyListeners();
    } catch (_) {
      // The failure stands with the text it already has.
    }
  }

  /// `status.agent` is the truth once a session has started: `caps` can only
  /// report what the host knew before one did, and a cold process knows no agent
  /// yet — so the capability is read here instead of needing a second open.
  void _adoptAgentCapabilities(AgyJson status) {
    if (_loadSessionAvailable) return;
    final AgyJson agent = asJsonOrEmpty(status['agent']);
    if (agent['loadSession'] == true) _loadSessionAvailable = true;
    if (agent['promptImages'] == true) _promptImages = true;
  }

  /// Keeps the host's own view of the child (pid, last exit code, stderr digest) so the page can
  /// repeat it verbatim when the session is not running.
  void _adoptRuntimeDetail(AgyJson status) {
    final AgyJson stderr = asJsonOrEmpty(status['stderr']);
    final Object? lines = stderr['lines'];
    _stderrLines = lines is num ? lines.toInt() : 0;
    final Object? kinds = stderr['kinds'];
    final Map<String, int> counts = <String, int>{};
    if (kinds is Map) {
      for (final Object? key in kinds.keys) {
        final Object? value = kinds[key];
        final String? name = stringOf(key);
        if (name != null && value is num) counts[name] = value.toInt();
      }
    }
    _stderrKinds = Map<String, int>.unmodifiable(counts);
    _lastStderrKind = stringOf(stderr['lastKind']);
    final Object? code = status['exitCode'];
    _exitCode = code is num ? code.toInt() : null;
    final Object? pid = status['pid'];
    _pid = pid is num ? pid.toInt() : null;
    final Object? died = status['diedAtMs'];
    _diedAtMs = died is num ? died.toInt() : null;
    _stopReason = stringOf(status['stopReason']);
  }

  /// With a child that died by itself, `failed` — not `stopped`, which would hide the exit code.
  void _adoptStatus(String state) {
    _adoptProcessState(state);
    switch (state) {
      case 'running':
        _setPhase(AgyPhase.ready);
      case 'starting' || 'stopping':
        _setPhase(AgyPhase.connecting);
      case 'failed':
        _setPhase(AgyPhase.failed);
        _sessionId = null;
        _sessionFailed = false;
        _error = _deathText();
        _forgetConfigOptions();
      case 'stopped':
        _setPhase(AgyPhase.stopped);
        _sessionId = null;
        _sessionFailed = false;
        _error = null;
        _forgetConfigOptions();
    }
    if (state == 'running') {
      _error = null;
      _hint = null;
      _failure = null;
    }
    notifyListeners();
  }

  /// One bounded sentence for a dead child: the exit code the host recorded, never its output.
  String _deathText() {
    final int? code = _exitCode;
    return code == null ? AgyText.processExitedUnknown : AgyText.processExited(code);
  }

  /// A session that ended takes its selectors with it: no picker survives the session it described.
  void _forgetConfigOptions() {
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelSwitching = false;
    _modelError = null;
  }

  /// Adopts one answer's selectors. `null` means the answer carried no `configOptions` at all,
  /// which is a fact of its own: the picker then says "the agent advertised nothing".
  void _adoptConfigOptions(List<AgyConfigOption>? options) {
    _configAnswered = options != null;
    _configOptions = options ?? const <AgyConfigOption>[];
  }

  /// Changes the session's model through ACP's `session/set_config_option`.
  ///
  /// The three properties that matter, in order:
  ///
  ///  - **Nothing moves before the agent confirms.** The visible selection is
  ///    `configOptions[model].currentValue`, and only the answer's own `configOptions` can change
  ///    it. A refusal keeps the previous model, sets [modelError] to the agent's words, and leaves
  ///    [phase], the transcript and a running turn completely alone — a model tap that fails is not
  ///    an engine fault and must never hide 停止.
  ///  - **Only advertised values.** [value] must be one of [modelChoices]; anything else is refused
  ///    here without a request, because a value the session did not list is not a choice.
  ///  - **Stale taps are dropped.** If the session, the op counter or the page changed while the
  ///    agent was answering, the answer is discarded instead of being applied to a session it does
  ///    not belong to.
  Future<bool> selectModel(String value) async {
    final AgyConfigOption? option = modelOption;
    final String? session = _sessionId;
    if (_disposed || _closing) return false;
    if (option == null || session == null) return false;
    if (_modelSwitching) return false;
    if (option.valueOf(value) == null) {
      _modelError = AgyText.modelNotListed;
      notifyListeners();
      return false;
    }
    if (option.currentValue == value) {
      // Already the live value: no request, no flicker.
      _modelError = null;
      return true;
    }
    final int op = _op;
    final int generation = _generation;
    _modelSwitching = true;
    _modelError = null;
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('setConfigOption', <String, Object?>{
          'sessionId': session,
          'configId': option.id,
          'value': value,
        }),
      );
      // The person may have stopped the child, switched sessions, or opened a new one meanwhile:
      // that answer then belongs to a session this page no longer shows.
      if (_staleOp(op) || _sessionId != session || _generation != generation) return false;
      if (!result.ok) {
        _modelError = _failureText(result.error, AgyText.modelSwitchFailed);
        return false;
      }
      // The answer must carry the session's complete selector state — a dependent option (a
      // reasoning level a model does not offer) is never left showing a value the agent dropped.
      // An answer without it confirms nothing, so nothing changes and the tap is reported as failed.
      final List<AgyConfigOption>? confirmed = result.configOptions;
      if (confirmed == null) {
        _modelError = AgyText.modelSwitchFailed;
        return false;
      }
      _adoptConfigOptions(confirmed);
      _modelError = null;
      return true;
    } on PlatformException catch (exception) {
      if (_staleOp(op) || _sessionId != session) return false;
      _modelError = _failureText(
        AgyFailure(code: exception.code, message: exception.message),
        AgyText.modelSwitchFailed,
      );
      return false;
    } finally {
      _modelSwitching = false;
      notifyListeners();
    }
  }

  /// A brand-new session. The page's one explicit "new session" action; it
  /// never loads old history and never re-sends it.
  Future<bool> newSession({String? cwd}) async {
    if (_disposed || _closing) return false;
    // A turn owns the page and the transcript it is writing. Swapping the session under it would
    // clear rows that are still arriving, so this is refused before anything is cleared.
    if (!canSwitchSession) return false;
    // Not a new act of its own: it runs inside the op that asked for it (a start, or the person's
    // press), and it must give up if a stop happened while the host was answering.
    final int op = _op;
    _permission = null;
    _permissionTimer?.cancel();
    transcript.clear();
    _seenSeq = -1;
    // The old session's selectors die with it: a new session's catalog is its own answer.
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelError = null;
    _replayCount = 0;
    _replayDropped = 0;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('newSession', <String, Object?>{if (cwd != null) 'cwd': cwd}),
      );
      if (_staleOp(op)) return false;
      if (!result.ok || result.sessionId == null || result.sessionId!.isEmpty) {
        _applySessionFailure(result.error);
        return false;
      }
      _sessionId = result.sessionId;
      _sessionFailed = false;
      _error = null;
      _hint = null;
      _failure = null;
      _adoptConfigOptions(result.configOptions);
      _setPhase(AgyPhase.ready);
      notifyListeners();
      return true;
    } on PlatformException catch (exception) {
      if (_staleOp(op)) return false;
      _applySessionFailure(AgyFailure(code: exception.code, message: exception.message));
      return false;
    }
  }

  /// Resumes exactly one stored session the person picked, through the host's
  /// official `loadSession` (ACP `session/load`). Nothing is replayed into the
  /// prompt: the transcript comes only from the updates the agent sends.
  Future<bool> loadSession(String sessionId) async {
    final String id = sessionId.trim();
    if (_disposed || _closing || id.isEmpty || !_loadSessionAvailable) return false;
    // Same rule as `newSession`: a running turn is never cleared under the person's eyes.
    if (!canSwitchSession) return false;
    // A host that is not running has no session to resume, and this page never starts one as a side
    // effect of loading: the answer is "no", the state is untouched, nothing is spawned.
    if (!_processUp) return false;
    final int op = _op;
    _permission = null;
    _permissionTimer?.cancel();
    transcript.clear();
    _seenSeq = -1;
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelError = null;
    _replayCount = 0;
    _replayDropped = 0;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('loadSession', <String, Object?>{'sessionId': id}),
      );
      if (_staleOp(op)) return false;
      if (!result.ok || result.sessionId == null) {
        _applySessionFailure(result.error, resume: true);
        return false;
      }
      _sessionId = result.sessionId;
      _sessionFailed = false;
      _error = null;
      _hint = null;
      _failure = null;
      // A reattach shows the **resumed session's** model: the agent's `session/load` answer carries
      // that session's own current values, so nothing the page believed before is reused.
      _adoptConfigOptions(result.configOptions);
      // The history the agent replayed before answering. It goes through the **same** fold live
      // updates use, so a replayed chunk and a live one become the same row shape, tool calls keep
      // their id, and nothing is written twice: the host already stopped buffering when it answered,
      // so every later update is a genuinely new step. Applied before this method returns, so a
      // caller may read `transcript` as settled.
      final AgyLoadReplay? replay = result.replay;
      _replayCount = 0;
      _replayDropped = 0;
      if (replay != null) {
        for (final AgyUpdate update in replay.items) {
          _applyUpdate(update);
        }
        _replayCount = replay.items.length;
        _replayDropped = replay.dropped;
      }
      _setPhase(AgyPhase.ready);
      notifyListeners();
      return true;
    } on PlatformException catch (exception) {
      if (!_staleOp(op)) {
        _applySessionFailure(AgyFailure(code: exception.code, message: exception.message), resume: true);
      }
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
  bool beginSend(String text, {List<Map<String, Object?>> images = const <Map<String, Object?>>[]}) {
    final String? session = _acceptSend(text, images);
    if (session == null) return false;
    unawaited(_runPrompt(session, text.trim(), images));
    return true;
  }

  Future<bool> send(String text, {List<Map<String, Object?>> images = const <Map<String, Object?>>[]}) {
    final String? session = _acceptSend(text, images);
    if (session == null) return Future<bool>.value(false);
    return _runPrompt(session, text.trim(), images);
  }

  String? _acceptSend(String text, [List<Map<String, Object?>> images = const <Map<String, Object?>>[]]) {
    if (_disposed || _closing) return null;
    final String trimmed = text.trim();
    final String? session = _sessionId;
    // An image with no words is still a prompt; nothing at all is not.
    if (trimmed.isEmpty && images.isEmpty || session == null) return null;
    // One turn at a time. A turn that has not settled still owns the session even when the host
    // already stopped answering its prompt (a timeout), and a stop in progress is not an
    // invitation to send: a second `session/prompt` now would overlap the first one.
    if (_turnOpen || _stopping || _phase == AgyPhase.busy) return null;
    if (_phase != AgyPhase.ready) {
      transcript.addNotice('error', AgyText.notReady);
      notifyListeners();
      return null;
    }
    // An image with no words is still something this person said: the row exists so the sent
    // pictures have a line to hang on (the bubble draws only the attachments for an empty text).
    if (trimmed.isNotEmpty || images.isNotEmpty) transcript.addUser(trimmed);
    _turnToken += 1;
    _turnOpen = true;
    _turnInFlight = true;
    _stopping = false;
    _stopEscalated = false;
    _cancelSent = false;
    _hostTurnId = null;
    _stopTimer?.cancel();
    _stopTimer = null;
    _setPhase(AgyPhase.busy);
    _error = null;
    _hint = null;
    _failure = null;
    notifyListeners();
    return session;
  }

  Future<bool> _runPrompt(
    String session,
    String text, [
    List<Map<String, Object?>> images = const <Map<String, Object?>>[],
  ]) async {
    final int token = _turnToken;
    String? stopReason;
    bool accepted = true;
    bool timedOut = false;
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('prompt', <String, Object?>{
          'sessionId': session,
          'text': text,
          if (images.isNotEmpty) 'images': images,
        }),
      );
      // The page moved on (a stop, a new turn, a closed page) while this call was out: its answer
      // belongs to a turn nobody is looking at any more.
      if (token != _turnToken) return false;
      if (!result.ok) {
        accepted = false;
        // `agy_timeout` is the one failure that does **not** mean the turn is over: the host's
        // window closed while the agent may still be generating. It is answered with a stop, never
        // with 「就绪」 and never with a retry.
        if (result.error?.code == 'agy_timeout') {
          timedOut = true;
          transcript.addNotice('aborted', AgyText.turnTimeoutStopping);
        } else {
          transcript.addNotice('error', _failureText(result.error, AgyText.sendFailed));
          _error = _failureText(result.error, AgyText.sendFailed);
          _hint = result.error?.hint;
          if (result.error?.isAuth == true) {
            _settleTurn();
            _setPhase(AgyPhase.authRequired);
            notifyListeners();
            return false;
          }
        }
      } else {
        stopReason = result.stopReason;
      }
    } on PlatformException catch (exception) {
      accepted = false;
      if (token != _turnToken) return false;
      if (exception.code == 'agy_timeout') {
        timedOut = true;
        transcript.addNotice('aborted', AgyText.turnTimeoutStopping);
      } else {
        transcript.addNotice('error', _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.sendFailed));
        _error = _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.sendFailed);
      }
      if (exception.code == 'agy_auth' || exception.code == 'auth_required') {
        _settleTurn();
        _setPhase(AgyPhase.authRequired);
        notifyListeners();
        return false;
      }
    } finally {
      _turnInFlight = false;
      if (token == _turnToken) {
        if (timedOut) {
          // The turn is the agent's until it settles. Ask for the stop once and keep the busy face:
          // the composer stays shut and the stop key keeps answering, so no second turn can start.
          unawaited(_requestStop());
        } else {
          _settleTurn(stopReason: stopReason);
        }
      }
      notifyListeners();
    }
    return accepted;
  }

  /// Stops the host process, then lets go of the event stream. The order is
  /// the point: the host's `stop` is owner-gated, so it must run while this
  /// page still owns the subscription, never after an unsubscribe.
  /// Stops the host — the person's explicit action, and the only way a running child ends.
  ///
  /// A stopped host keeps no session; the conversation stays on this device (its rows are the
  /// page's, not the agent's), so a later start can load it again.
  Future<void> shutdown() async {
    // First: take the page over. Whatever start or status read is in flight is now stale, so no
    // answer of theirs can land on top of this stop.
    _beginOp();
    // A process stop ends the turn too: nothing is left to wait for, so the row is closed here
    // rather than left streaming forever. It is closed **quietly** — this path also runs when the
    // page is simply closing (`close`), and a "已停止。" row must not be written into the saved
    // conversation for someone who only navigated away. The session goes with the process.
    _turnInFlight = false;
    if (_turnOpen) _settleTurn();
    _permission = null;
    _permissionTimer?.cancel();
    _sessionFailed = false;
    // The stop is owner-gated on the host: claim the subscription before asking, so a stop pressed
    // from the engine row (before any chat page was opened) is the person's stop, not a refusal.
    _ensureSubscribed();
    String? refused;
    try {
      final AgyCallResult stopped = AgyCallResult.from(await transport.call('stop'));
      // A refusal is answered as `{ok:false, error:{code}}`, never thrown: ignoring it here would
      // report a stop that did not happen.
      if (!stopped.ok) refused = stopped.error?.code ?? 'unknown';
    } catch (_) {
      // Already stopped or the channel is gone: the state below is still the truth.
    }
    _error = null;
    notifyListeners();
    try {
      final AgyJson status = await transport.call('status');
      _adoptRuntimeDetail(status);
      final String state = stringOf(status['state']) ?? '';
      switch (state) {
        case 'running' || 'stopping':
          // The child is still there: the page says so and keeps 停止 reachable instead of claiming
          // it ended. With a refusal on record, name the host's own code.
          _processUp = true;
          if (refused != null) {
            _applyFailure(
              AgyFailure(code: refused, message: AgyText.stopRefused(refused)),
              AgyText.stopRefused(refused),
            );
          } else if (_sessionId == null) {
            // The child is still up and this page has no session: the same state as a fresh
            // attach — 停止 reachable, and 重试 opens a session — instead of a bare 「agy 出错」
            // with no key that does anything.
            _applyNoSession();
          } else {
            _setPhase(AgyPhase.ready);
          }
        case 'failed':
          _sessionId = null;
          _processUp = false;
          _forgetConfigOptions();
          _setPhase(AgyPhase.failed);
          _error = _deathText();
        default:
          // `stopped`, and also `starting`: a cancelled start must never leave the page sitting on
          // 「正在启动」 with no way out of it.
          _sessionId = null;
          _processUp = false;
          _forgetConfigOptions();
          _setPhase(AgyPhase.stopped);
      }
      notifyListeners();
    } catch (_) {
      // A status that cannot be read does not undo the stop.
      _sessionId = null;
      _processUp = false;
      _setPhase(AgyPhase.stopped);
      notifyListeners();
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
  Future<void> cancel() => stopTurn();

  /// The stop key: ends the **turn**, never the process.
  ///
  /// The page answers the finger first — [stopping] flips and the listener is told before anything
  /// is awaited — and only then is one `session/cancel` sent. The process and the session are left
  /// exactly as they were, so the next message goes to the same conversation; the turn is not over
  /// until the agent says so, which is why the page stays `busy` (and the composer shut) until a
  /// settle arrives.
  ///
  /// A second press does nothing: one turn gets one stop instruction.
  Future<void> stopTurn() async {
    if (_disposed || _closing) return;
    if (!_turnOpen) {
      // A page that only knows 「生成中」 (a host that reports the phase without a turn, an older
      // build) still gets a key that does something: the turn is adopted rather than the press
      // being answered with nothing.
      if (_phase != AgyPhase.busy || _sessionId == null) return;
      _turnOpen = true;
    }
    if (_stopping) return;
    await _requestStop();
  }

  /// Sends the one stop this turn gets and starts the bounded wait.
  ///
  /// Called by the person ([stopTurn]) and by the turn itself when the host's window closed before
  /// the agent answered. Both mean the same thing on the wire, and [cancelSent] makes sure only one
  /// of them writes.
  Future<void> _requestStop() async {
    if (_cancelSent || !_turnOpen || _disposed) return;
    _cancelSent = true;
    _stopping = true;
    _armStopDeadline();
    notifyListeners();
    final String? session = _sessionId;
    if (session == null) return;
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('cancel', <String, Object?>{'sessionId': session}),
      );
      if (!_turnOpen || _disposed) return;
      if (!result.ok) {
        // A refused stop (another entry owns the session, or the child is already gone) is not
        // retried here: the bounded wait keeps running, so the person still gets the one control
        // that can end it instead of a page that silently believes it stopped.
        notifyListeners();
        return;
      }
      // The host's own word about the turn *after* the instruction. `idle` means there was nothing
      // left to stop and no answer is coming: the turn is over, nobody has to wait for an event.
      final String? turn = result.turn;
      if (turn == 'idle' && !_turnInFlight) {
        _settleTurn(stopReason: 'cancelled');
      } else if (turn == 'stuck') {
        _escalateStop();
      }
      notifyListeners();
    } on PlatformException catch (exception) {
      if (!_turnOpen) return;
      transcript.addNotice('error', _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.failedTitle));
      notifyListeners();
    }
  }

  /// The bounded wait: past it, the page stops waiting for the agent to acknowledge.
  void _armStopDeadline() {
    _stopTimer?.cancel();
    _stopTimer = Timer(stopGrace, () {
      if (!_disposed) _escalateStop();
    });
  }

  /// Offers the explicit process stop. It never presses it: no automatic kill, ever.
  void _escalateStop() {
    if (!_turnOpen || _stopEscalated) return;
    _stopEscalated = true;
    notifyListeners();
  }

  /// Ends the turn on this page, once.
  ///
  /// [stopReason] is the agent's own (`cancelled`, `end_turn`, …), so the row says how it ended and
  /// the "已停止。" notice is added by the transcript itself, exactly once. A settle that names a
  /// different turn ([token], or a host `turnId` that is not the one this page is watching) is a
  /// stale one and changes nothing.
  void _settleTurn({String? stopReason, int? token}) {
    if (token != null && token != _turnToken) return;
    if (!_turnOpen) return;
    _turnOpen = false;
    _turnInFlight = false;
    _stopping = false;
    _stopEscalated = false;
    _cancelSent = false;
    _hostTurnId = null;
    _stopTimer?.cancel();
    _stopTimer = null;
    transcript.finish(stopReason: stopReason);
    if (_phase == AgyPhase.busy) _setPhase(AgyPhase.ready);
    notifyListeners();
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
            // No child, no turn: nothing will ever settle it, so the page closes it here (quietly —
            // the engine row's own words say why) instead of staying busy for ever.
            if (_turnOpen) _settleTurn();
            _setPhase(AgyPhase.stopped);
          case 'error' || 'failed':
            // The child is gone: say so, and read the one quiet status that names its exit code.
            if (_turnOpen) _settleTurn();
            _adoptStatus('failed');
            unawaited(_adoptFailureDetail());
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
      case AgyTurnEvent(:final String state, :final int? turnId, :final String? stopReason):
        _applyTurnState(state, turnId: turnId, stopReason: stopReason);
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

  /// Adopts the host's `turn` from a status answer.
  ///
  /// Three cases, and they are not the same:
  ///
  ///  - this page already owns a turn: the host's value belongs to the turn it started, and only a
  ///    `turn` event may settle it — a status read never ends a turn;
  ///  - nobody owns a turn and the host says `idle`: nothing happened;
  ///  - nobody owns a turn and the host names a live one (a page attached to a host that is already
  ///    generating, or stopping): the turn is **adopted**, so the page shows the busy face and the
  ///    stop key instead of claiming 「就绪」 for a session it cannot send to.
  void _adoptHostTurn(String? turn, int? turnId) {
    if (turn == null || turn == 'idle') return;
    if (_turnOpen) {
      // Our own turn: the id is how a later settle is matched to it.
      if (turnId != null && _hostTurnId == null) _hostTurnId = turnId;
      return;
    }
    _turnOpen = true;
    _turnInFlight = false;
    _hostTurnId = turnId;
    _stopping = turn == 'cancelling' || turn == 'stuck';
    _stopEscalated = turn == 'stuck';
    _cancelSent = _stopping;
    if (_stopping) _armStopDeadline();
    _setPhase(AgyPhase.busy);
  }

  /// The host's own view of the one turn, as it changes.
  ///
  /// [AgyTurnEvent.state] never rewrites the transcript: the rows are the agent's updates, and the
  /// turn is a fact about whether the page may send. `idle` is the only terminal one, and it is
  /// applied only to the turn this page is watching ([turnId]): a settle for an older turn is
  /// stale, and a settle while our own prompt call is still out is left to that call's return —
  /// both paths end in the same [settle turn](_settleTurn) and it happens once.
  void _applyTurnState(String state, {int? turnId, String? stopReason}) {
    switch (state) {
      case 'prompting' || 'cancelling' || 'stuck':
        if (!_turnOpen) {
          // A turn on a host this page only just attached to: adopt it like `status.turn`.
          _adoptHostTurn(state, turnId);
        } else {
          if (turnId != null) _hostTurnId ??= turnId;
          if (state == 'cancelling' && !_stopping) {
            // A stop is already on the wire (from this page or the host's own window): the page
            // must not look ready for another turn meanwhile.
            _stopping = true;
            _cancelSent = true;
            _armStopDeadline();
          }
          if (state == 'stuck') _escalateStop();
        }
      case 'idle':
        // A prompt call still out settles the turn itself, with the agent's own stopReason.
        if (_turnInFlight) return;
        if (_hostTurnId != null && turnId != null && turnId != _hostTurnId) return;
        _settleTurn(stopReason: stopReason ?? 'cancelled');
        return;
      default:
        return;
    }
    notifyListeners();
  }

  void _applyUpdate(AgyUpdate update) {
    switch (update) {
      // A replayed line of the person's. Live prompts never produce this: the person's row is added
      // before the request goes out, so only history replay can create one here.
      case AgyUserTextUpdate(:final String text):
        if (text.trim().isNotEmpty) transcript.addUser(text);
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
      // The agent changed a selector itself. This is the same truth as an answer to a set, so the
      // picker follows it — and it touches nothing else: no phase, no transcript row, no turn.
      case AgyConfigOptionsUpdate(:final List<AgyConfigOption> options):
        _adoptConfigOptions(options);
        _modelError = null;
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

  /// Starts a lifecycle act and returns its token. The token is what makes an answer safe to apply:
  /// see [staleOp].
  int _beginOp() => ++_op;

  /// True when a newer act (start, stop, attach-read) has taken the page over, or the page is gone.
  ///
  /// Every continuation that would set state checks this before it does: a slow `status` landing
  /// after the person pressed 停止 must be dropped, not applied on top of the stop.
  bool _staleOp(int op) => op != _op || _disposed || _closing;

  /// A turn is streaming right now: a read must leave the phase `busy` — that is where the stop key
  /// lives — and only a death may end it from outside.
  bool get _busyTurn => _phase == AgyPhase.busy && _turnOpen;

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

  /// The child is up and this page has no session, with no failure of its own: a fresh attach.
  ///
  /// Same controls as a session failure (停止 + 重试), its own words: there is no host code to quote,
  /// because nothing was refused — the session simply was never opened.
  void _applyNoSession() {
    _sessionFailed = true;
    _forgetConfigOptions();
    _error = AgyText.sessionMissingBody;
    _hint = null;
    _setPhase(AgyPhase.failed);
    notifyListeners();
  }

  /// A failure in the **session** half of a start, with the child still up.
  ///
  /// Two facts must survive to the screen: the host's own code (it is a fixed vocabulary, never
  /// content), and which step failed — so the recovery offered is 停止 or 重试, not a start the host
  /// would refuse as `agy_busy`. The generic [AgyText.failedBody] cannot do that: it claims the
  /// child is gone, which is exactly wrong here.
  void _applySessionFailure(AgyFailure? failure, {bool resume = false}) {
    _failure = failure;
    _hint = failure?.hint;
    if (failure?.isAuth == true) {
      // Only the stable rejection contract counts as a sign-in (`auth` / `auth_required`). The
      // generic `agy_rejected` is exactly that — a refusal — and must not be relabelled as a login
      // problem the person cannot act on.
      // A sign-in is its own stage: the page guides the person instead of offering a retry loop.
      _sessionFailed = false;
      _error = AgyText.authBody;
      _hint = failure?.hint ?? AgyText.authHint;
      _setPhase(AgyPhase.authRequired);
      notifyListeners();
      return;
    }
    _sessionFailed = true;
    _error = AgyText.sessionFailedStage(
      code: failure?.code ?? 'unknown',
      childUp: _processUp,
      resume: resume,
    );
    _setPhase(AgyPhase.failed);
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
    _stopTimer?.cancel();
    unawaited(_events?.cancel());
    unawaited(transport.dispose());
    super.dispose();
  }
}
