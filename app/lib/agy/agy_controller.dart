// Antigravity (agy) session state: one local ACP session, the rows it produced,
// and every permission request the agent is still waiting on — kept by its own ACP
// request id, in arrival order (`AgyPermissionQueue`), because ACP never promised one
// prompt at a time.
//
// This controller owns no DSH session and no provider. It speaks only the typed
// methods in `agy_wire.dart`; the Kotlin host owns ACP.
library;

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show ChatItem, NoticeChatItem, ToolChatItem, ToolStatus;
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/services.dart';

import '../state/attachments.dart' show DraftAttachment;
import 'agy_permission_queue.dart';
import 'agy_text.dart';
import 'agy_transcript.dart';
import 'agy_turn_draft.dart';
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

  /// Every request the agent is still waiting on, by its own ACP request id.
  ///
  /// ACP never promised one prompt at a time and the host does not assume it either
  /// (`AgyAcpClient` keeps a map with one scheduled expiry per request id). This used
  /// to be a single field, which could only ever show the newest request; the rest
  /// stayed pending in the agent, invisible, until their own deadline cancelled them.
  final AgyPermissionQueue _permissions = AgyPermissionQueue();

  /// One timer for the queue: it sleeps until the **earliest** deadline, prunes what
  /// is due, and re-arms. Never a timer per request, and never an answer by itself.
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

  /// What the turn in flight was given, taken on the synchronous path that accepted it.
  ///
  /// A failure answers long after the composer was cleared, so the only moment these words and
  /// pictures can be kept is here: a copy lives exactly as long as the turn, and a turn that ends
  /// cleanly lets it go (the text is in the transcript, the pictures in `AgySentImages`).
  String _turnText = '';
  List<DraftAttachment> _turnPictures = const <DraftAttachment>[];

  /// Tool rows the transcript already had when this turn was accepted: the baseline a failure is
  /// measured against, so the page can warn about side effects a resend would repeat.
  int _turnToolRows = 0;

  /// The failed turns this page may still offer back, one per failure row. Memory only, bounded,
  /// and scoped to its own session — see `agy_turn_draft.dart`.
  final AgyTurnDrafts _failedTurns = AgyTurnDrafts();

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

  /// The last turn state the host pushed for the turn on screen (`prompting`/`cancelling`/`stuck`/`idle`).
  /// The stop path reads it to know what the host already said, instead of guessing from its absence.
  String? _hostTurnState;

  /// This turn's `prompting` proof has been seen. If the stop's `idle` answer arrives *after* it,
  /// the event that would resend the stop is already behind us — see [_requestStop].
  bool _promptingSeen = false;

  /// The one bounded follow-up a stop gets when its first `idle` answer lands after `prompting`.
  bool _stopFollowUp = false;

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

  /// A session open (`newSession` / `loadSession`) is in flight: the picker waits instead of
  /// claiming the agent offered nothing.
  bool _sessionOpening = false;

  /// A `setConfigOption` call is in flight for the current selection.
  bool _modelSwitching = false;
  Object? _executionModeRequest;
  String? _executionModeError;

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

  /// The request that has been waiting longest; null when nothing is pending.
  ///
  /// Kept for callers that only ever had one card to draw. The page reads
  /// [pendingPermissions] and answers by id, because a click on one row must never be
  /// able to answer another request.
  AgyPermissionEvent? get permission => _permissions.oldest;

  /// Every pending request, oldest first. The queue is the truth: the notice above the
  /// composer shows [pendingPermissionCount], and opening it lists exactly this.
  List<AgyPermissionEvent> get pendingPermissions => _permissions.pending;

  int get pendingPermissionCount => _permissions.length;

  bool get hasPendingPermission => _permissions.isNotEmpty;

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

  bool get canSend => _phase == AgyPhase.ready && _sessionId != null && _executionModeRequest == null;

  // These are the documented agy CLI execution modes. The list is a semantic
  // filter, never a fallback catalog: ACP `category: mode` alone is only a hint.
  static const Set<String> _agyExecutionModes = <String>{'default', 'accept-edits', 'auto', 'plan'};

  static AgyConfigOption? _executionModeIn(List<AgyConfigOption> options) {
    for (final AgyConfigOption option in options) {
      if (option.id == 'mode' &&
          option.category == 'mode' &&
          _agyExecutionModes.contains(option.currentValue) &&
          option.valueOf(option.currentValue!) != null) {
        return option;
      }
    }
    return null;
  }

  AgyConfigOption? get executionModeOption => _sessionId == null ? null : _executionModeIn(_configOptions);

  List<AgyConfigValue> get executionModeChoices => <AgyConfigValue>[
    for (final AgyConfigValue choice in executionModeOption?.options ?? const <AgyConfigValue>[])
      if (_agyExecutionModes.contains(choice.value)) choice,
  ];

  bool get executionModeSwitching => _executionModeRequest != null;
  String? get executionModeError => _executionModeError;

  bool get canSelectExecutionMode =>
      canSwitchSession &&
      _phase == AgyPhase.ready &&
      !_sessionOpening &&
      !_sessionFailed &&
      !_stopping &&
      !hasPendingPermission &&
      !_modelSwitching &&
      executionModeOption != null;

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
    if (_modelSwitching) return _modelPhaseBase == AgyModelPhase.failed ? AgyModelPhase.failed : AgyModelPhase.loading;
    return _modelPhaseBase;
  }

  AgyModelPhase get _modelPhaseBase {
    if (_modelError != null) return AgyModelPhase.failed;
    if (_sessionId == null) {
      // A session is being opened right now: nothing has been read yet, so the picker waits rather
      // than claiming the agent offered nothing.
      return _sessionOpening ? AgyModelPhase.loading : AgyModelPhase.unavailable;
    }
    if (!_configAnswered) return AgyModelPhase.loading;
    final AgyConfigOption? option = modelOption;
    if (option == null) return AgyModelPhase.unavailable;
    if (option.currentValue == null || option.currentValue!.isEmpty) return AgyModelPhase.unavailable;
    return AgyModelPhase.ready;
  }

  /// One sentence for why there is nothing to choose, from the actual state.
  String? get modelReason {
    if (_modelError != null) return _modelError;
    if (_sessionId == null) {
      return _sessionOpening ? AgyText.modelReasonLoading : AgyText.modelReasonNoSession;
    }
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
      !_disposed && !_closing && !_turnOpen && !_turnInFlight && !executionModeSwitching && _phase != AgyPhase.busy;

  /// The selection the person can make right now.
  bool get canSelectModel =>
      !_disposed &&
      !_closing &&
      !_modelSwitching &&
      !executionModeSwitching &&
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
        // A dead child cannot answer a turn any more, so nothing is left that could settle it. A
        // turn this page holds a prompt call for is settled by that call's own return; one it merely
        // **adopted** (a page that attached mid-turn) has no such call, and leaving it open would
        // keep the composer shut for ever — even after a restart makes the page `ready` again.
        if (_turnOpen && !_turnInFlight) _settleTurn();
        _setPhase(AgyPhase.failed);
        _sessionId = null;
        _sessionFailed = false;
        _error = _deathText();
        _forgetConfigOptions();
      case 'stopped':
        // Same rule: no child, no turn. Quiet — the engine row's own words say why.
        if (_turnOpen && !_turnInFlight) _settleTurn();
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
    _sessionOpening = false;
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelSwitching = false;
    _modelError = null;
    _executionModeRequest = null;
    _executionModeError = null;
  }

  /// Adopts the selectors of **an answer that arrived**. `null` means that answer carried no
  /// `configOptions` field at all — a fact about the session ("it advertised nothing"), not a read
  /// still in flight, so the picker says so instead of spinning forever.
  ///
  /// `_configAnswered` therefore tracks "the current session has answered", and only stays false
  /// between opening a session (`newSession` / `loadSession` clear it) and that answer.
  void _adoptConfigOptions(List<AgyConfigOption>? options) {
    _configAnswered = true;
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
    if (_modelSwitching || executionModeSwitching) return false;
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

  /// Sets one explicitly chosen execution mode through the live ACP session.
  Future<bool> selectExecutionMode(String value, {required AgyConfigOption offered}) async {
    final String? session = _sessionId;
    if (session == null || !canSelectExecutionMode || !identical(offered, executionModeOption)) return false;
    if (!_agyExecutionModes.contains(value) || offered.valueOf(value) == null) return false;
    if (offered.currentValue == value) return true;

    final Object request = Object();
    final int op = _op;
    final int generation = _generation;
    bool stillCurrent() =>
        identical(_executionModeRequest, request) &&
        !_staleOp(op) &&
        _sessionId == session &&
        _generation == generation;

    _executionModeRequest = request;
    _executionModeError = null;
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('setConfigOption', <String, Object?>{
          'sessionId': session,
          'configId': offered.id,
          'value': value,
        }),
      );
      if (!stillCurrent()) return false;
      final List<AgyConfigOption>? confirmed = result.configOptions;
      if (!result.ok || confirmed == null || _executionModeIn(confirmed)?.currentValue != value) {
        _executionModeError = AgyText.executionModeUnconfirmed;
        return false;
      }
      _adoptConfigOptions(confirmed);
      return true;
    } on PlatformException {
      if (stillCurrent()) _executionModeError = AgyText.executionModeUnconfirmed;
      return false;
    } finally {
      if (identical(_executionModeRequest, request)) {
        _executionModeRequest = null;
        if (!_disposed) notifyListeners();
      }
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
    transcript.clear();
    _seenSeq = -1;
    // The old session's selectors die with it: a new session's catalog is its own answer.
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelError = null;
    _executionModeError = null;
    _replayCount = 0;
    _replayDropped = 0;
    _sessionOpening = true;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('newSession', <String, Object?>{if (cwd != null) 'cwd': cwd}),
      );
      if (_staleOp(op)) {
        _sessionOpening = false;
        return false;
      }
      if (!result.ok || result.sessionId == null || result.sessionId!.isEmpty) {
        _applySessionFailure(result.error);
        return false;
      }
      _sessionId = result.sessionId;
      _sessionFailed = false;
      _error = null;
      _hint = null;
      _failure = null;
      // The host answered: the switch happened, and it cancels its own permission table on
      // `newSession` (AgyAcpClient.cancelAllPermissions), so the old session's cards are already
      // unanswerable — nothing to acknowledge, nothing hidden on a guess. On a **refused** switch
      // the old session is still current, so its cards stay.
      await clearPendingPermissions(AgyText.permissionSessionChangedNotice);
      _adoptConfigOptions(result.configOptions);
      _sessionOpening = false;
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
    transcript.clear();
    _seenSeq = -1;
    _configOptions = const <AgyConfigOption>[];
    _configAnswered = false;
    _modelError = null;
    _executionModeError = null;
    _replayCount = 0;
    _replayDropped = 0;
    _sessionOpening = true;
    _setPhase(AgyPhase.connecting);
    notifyListeners();
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('loadSession', <String, Object?>{'sessionId': id}),
      );
      if (_staleOp(op)) {
        _sessionOpening = false;
        return false;
      }
      if (!result.ok || result.sessionId == null) {
        _applySessionFailure(result.error, resume: true);
        return false;
      }
      _sessionId = result.sessionId;
      _sessionFailed = false;
      _error = null;
      _hint = null;
      _failure = null;
      // Same rule as `newSession`: `session/load` cancels the prompts it meets on the host side
      // (AgyAcpClient counts them), so the old cards are unanswerable the moment the load is
      // answered — and only then. A refused load leaves them where they were.
      await clearPendingPermissions(AgyText.permissionSessionChangedNotice);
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
      _sessionOpening = false;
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

  // ── a failed turn, back in the composer ─────────────────────────────────────
  //
  // The person's own act, and never a resend: the page fills the composer from the copy, and this
  // class still owns the only `prompt` call in the app. A copy is offered only while its own
  // session is the one on screen and no turn is running — a turn that has not finished has not
  // failed yet, and its own row does not exist.

  /// A turn is still open: no copy may be offered while it is.
  ///
  /// A copy is a message the person could send, and `_acceptSend` refuses that while a turn is
  /// running, so offering it would be a key that cannot work — and, worse, it could put the words
  /// of a turn that is still in flight back in the composer as if it had failed.
  ///
  /// Merge note: when the lifecycle branch lands (`turnOpen` / `stopping`), this body becomes
  /// `turnOpen || stopping` — the same fact, with the timeout/stuck cases included.
  bool get _turnUnsettled => _turnInFlight || _phase == AgyPhase.busy;

  /// The failed turn behind one notice row, when this page may still put it back.
  AgyTurnDraft? draftForNotice(int noticeSeq) {
    if (_disposed || _closing || _turnUnsettled) return null;
    final AgyTurnDraft? draft = _failedTurns.of(noticeSeq);
    if (draft == null || draft.sessionId != _sessionId) return null;
    return draft;
  }

  /// Uses one copy up, once it is in the composer.
  ///
  /// Taking it (rather than reading it twice) is what keeps one failure to one restore: the row
  /// loses its key, and a second tap cannot put the same turn in the composer again.
  AgyTurnDraft? takeDraftForNotice(int noticeSeq) {
    final AgyTurnDraft? draft = draftForNotice(noticeSeq);
    if (draft == null) return null;
    _failedTurns.take(noticeSeq);
    notifyListeners();
    return draft;
  }

  /// How many failed turns are still offerable: the store's bound, for tests and diagnostics.
  int get failedTurnCount => _failedTurns.length;

  /// Sends what the person typed straight to this session. No queue, no slash
  /// commands, no DSH prompt.
  ///
  /// [beginSend] is the page's path: it answers synchronously whether the text
  /// was accepted, so the composer only clears a draft that really went out.
  /// [send] keeps the same acceptance rule and returns the turn's outcome for
  /// tests and other callers.
  bool beginSend(
    String text, {
    List<Map<String, Object?>> images = const <Map<String, Object?>>[],
    List<DraftAttachment> pictures = const <DraftAttachment>[],
  }) {
    final String? session = _acceptSend(text, images, pictures);
    if (session == null) return false;
    unawaited(_runPrompt(session, text.trim(), images));
    return true;
  }

  Future<bool> send(
    String text, {
    List<Map<String, Object?>> images = const <Map<String, Object?>>[],
    List<DraftAttachment> pictures = const <DraftAttachment>[],
  }) {
    final String? session = _acceptSend(text, images, pictures);
    if (session == null) return Future<bool>.value(false);
    return _runPrompt(session, text.trim(), images);
  }

  String? _acceptSend(
    String text, [
    List<Map<String, Object?>> images = const <Map<String, Object?>>[],
    List<DraftAttachment> pictures = const <DraftAttachment>[],
  ]) {
    if (_disposed || _closing || executionModeSwitching) return null;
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
    // The turn's own copy, kept before anything can fail: this is the synchronous half of the
    // send, and the composer is cleared right after it, so a later failure has nothing else.
    _turnText = trimmed;
    _turnPictures = List<DraftAttachment>.unmodifiable(pictures);
    _turnToolRows = _toolRows();
    _turnToken += 1;
    _promptingSeen = false;
    _stopFollowUp = false;
    _hostTurnState = null;
    _turnOpen = true;
    _turnInFlight = true;
    _stopping = false;
    _stopEscalated = false;
    _cancelSent = false;
    _hostTurnId = null;
    _hostTurnState = null;
    _promptingSeen = false;
    _stopFollowUp = false;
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
          final int notice = transcript.addNotice('error', _failureText(result.error, AgyText.sendFailed)).seq;
          _keepFailedTurn(
            noticeSeq: notice,
            delivery: agyDeliveryOf(ok: false, code: result.error?.code),
            code: result.error?.code,
          );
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
        final AgyFailure failure = AgyFailure(code: exception.code, message: exception.message);
        final int notice = transcript.addNotice('error', _failureText(failure, AgyText.sendFailed)).seq;
        // A channel error carries a code from the host's own vocabulary; one it does not
        // name is "unknown", which is what the copy says rather than "agy never saw it".
        _keepFailedTurn(
          noticeSeq: notice,
          delivery: agyDeliveryOf(ok: false, code: exception.code),
          code: exception.code,
        );
        _error = _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.sendFailed);
      }
      if (exception.code == 'agy_auth' || exception.code == 'auth_required') {
        _settleTurn();
        _setPhase(AgyPhase.authRequired);
        notifyListeners();
        return false;
      }
    } catch (exception) {
      // Anything the channel throws that is not a `PlatformException` (a decoder, a disposed
      // engine) still ends the turn as a failure: the copy has to be kept either way, and the
      // page must not be left on `busy` with the words gone.
      accepted = false;
      final int notice = transcript.addNotice('error', AgyText.sendFailed).seq;
      _keepFailedTurn(noticeSeq: notice, delivery: AgyTurnDelivery.unknown);
      _error = AgyText.sendFailed;
    } finally {
      _turnInFlight = false;
      if (token == _turnToken) {
        if (timedOut) {
          // The turn is the agent's until it settles. Ask for the stop once and keep the busy face:
          // the composer stays shut and the stop key keeps answering, so no second turn can start.
          unawaited(_requestStop());
        } else {
          _settleTurn(stopReason: stopReason);
          // agy declining the turn is a failed turn with a row of its own: `finish`
          // has just written it, and that row is where the copy is offered. The prompt
          // did reach agy, so it is `accepted`.
          if (stopReason == 'refusal') {
            _keepFailedTurn(noticeSeq: _lastNoticeSeq, delivery: AgyTurnDelivery.accepted);
          }
        }
        _turnText = '';
        _turnPictures = const <DraftAttachment>[];
      }
      notifyListeners();
    }
    return accepted;
  }

  /// Tool rows in the transcript: a failed turn is measured against the count it started with.
  int _toolRows() => transcript.items.where((ChatItem item) => item is ToolChatItem).length;

  /// The seq of the newest row, when it is a notice: `finish` writes the turn's own last word.
  int get _lastNoticeSeq {
    final List<ChatItem> items = transcript.items;
    if (items.isEmpty) return 0;
    final ChatItem last = items.last;
    return last is NoticeChatItem ? last.seq : 0;
  }

  /// Remembers one failed turn so its row can offer 「恢复到输入框」.
  ///
  /// It never sends anything and never retries: it keeps the copy, and the person decides what to
  /// do with it. The copy is bounded and memory-only (`AgyTurnDrafts`), and it is dropped with the
  /// session it belongs to — the page checks the session before offering it.
  void _keepFailedTurn({required int noticeSeq, required AgyTurnDelivery delivery, String? code}) {
    // A timeout is not a settled turn: the turn stays open (lifecycle: `turnOpen`) until it is
    // stopped or its answer lands, so there is no row that may offer a copy and the composer
    // would refuse a send anyway. Nothing is kept, and nothing is promised.
    if (code == 'agy_timeout') return;
    final String session = _sessionId ?? '';
    if (session.isEmpty || noticeSeq <= 0) return;
    final int tools = _toolRows() - _turnToolRows;
    final AgyTurnDraft draft = AgyTurnDraft(
      sessionId: session,
      noticeSeq: noticeSeq,
      text: _turnText,
      images: _turnPictures,
      delivery: delivery,
      toolCalls: tools < 0 ? 0 : tools,
      code: code,
    );
    if (draft.isEmpty) return;
    _failedTurns.keep(draft);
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
    // Only an acknowledged stop takes the approvals with it: `stop` reaps the child, and its
    // permission table dies with the process, so no wire cancellation is owed. A refused stop
    // leaves them alone — the child is still up, and those prompts are still answerable.
    if (refused == null) await clearPendingPermissions(AgyText.permissionCancelledNotice);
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
  /// A second press writes nothing: one turn gets one stop instruction. The one exception is a
  /// stop that was **too early** to reach the agent (the prompt had not started yet) — that one
  /// wrote nothing, so the key still works until it does.
  Future<void> stopTurn() async {
    if (_disposed || _closing) return;
    if (!_turnOpen) {
      // A page that only knows 「生成中」 (a host that reports the phase without a turn, an older
      // build) still gets a key that does something: the turn is adopted rather than the press
      // being answered with nothing.
      if (_phase != AgyPhase.busy || _sessionId == null) return;
      _turnOpen = true;
    }
    if (_stopping && _cancelSent) return;
    await _requestStop();
  }

  /// Sends the one stop this turn gets and starts the bounded wait.
  ///
  /// Called by the person ([stopTurn]) and by the turn itself when the host's window closed before
  /// the agent answered. Both mean the same thing on the wire, and [cancelSent] makes sure only one
  /// of them writes.
  ///
  /// The stop belongs to **the turn and the session that were on screen when the key was pressed**.
  /// The stamps are taken before the first await, and every continuation compares them: a turn that
  /// settles and a newer message that is accepted while the answer is in flight must not be
  /// stopped, settled, escalated — or, worse, stripped of the approvals that are the new turn's.
  Future<void> _requestStop() async {
    if (_cancelSent || !_turnOpen || _disposed) return;
    _cancelSent = true;
    _stopping = true;
    _armStopDeadline();
    notifyListeners();
    final String? session = _sessionId;
    if (session == null) return;
    final int stamp = _generation;
    final int stampTurn = _turnToken;
    // The approvals that belong to **this** stop: the ones waiting when the key was pressed. A card
    // admitted later belongs to whatever turn is running then, and its id is not on this list.
    final Set<String> approvals = _permissions.pending.map((AgyPermissionEvent request) => request.requestId).toSet();
    bool mine() => !_disposed && _turnOpen && _sessionId == session && _generation == stamp && _turnToken == stampTurn;
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('cancel', <String, Object?>{'sessionId': session}),
      );
      if (!result.ok) {
        // A refused stop answers nothing and cancels nobody: the answer only matters while the turn
        // it was asked for is still on screen.
        if (!mine()) return;
        // A refused stop (another entry owns the session, or the child is already gone) is not
        // retried here: the bounded wait keeps running, so the person still gets the one control
        // that can end it instead of a page that silently believes it stopped. The approvals stay
        // exactly where they were -- the turn is still running, so those prompts are still the
        // person's to answer, and hiding them would be the bug this path exists to avoid.
        notifyListeners();
        return;
      }
      // Where the turn stood when the stop was accepted. Read here, not after the approvals clear:
      // it is the host's word about *this* turn, and nothing later can change what it said.
      final String? turn = result.turn;
      // The stop was **accepted**, so the approvals that were waiting when the key was pressed are
      // dead — they belonged to the turn that stop was for, and the agent must be told, one wire
      // cancellation each. That is true even if the page has moved on meanwhile (a card of the turn
      // on screen now is not on [approvals] and is never touched); the row, though, is only added
      // when this stop still belongs to the turn the person is looking at.
      final bool stillMine = mine();
      await clearPendingPermissions(
        stillMine ? AgyText.permissionCancelledNotice : '',
        tellAgent: true,
        only: approvals,
      );
      // An await later: settling and escalating are about the turn this stop was accepted for, so
      // they happen only while that turn is still the one on screen.
      if (!mine()) return;
      if (turn == 'idle') {
        if (_turnInFlight) {
          // **Too early**: the host had no turn to stop because the prompt had not reached the
          // agent yet, so nothing was cancelled and nothing will be settled by an answer. The stop
          // stays asked for, and the one instruction this turn still owes is sent when the turn
          // really starts (see `_applyTurnState('prompting')`).
          _cancelSent = false;
          // `prompting` may already have been delivered before this `idle` answer, in which case the
          // event that resends the stop has already happened and waiting for another would wait
          // forever. Send the one follow-up this turn is allowed now -- but never over a host that
          // already reports `cancelling` or `stuck`, which is a stop already on its way.
          final String? pushed = _hostTurnState;
          if (_promptingSeen && !_stopFollowUp && pushed != 'cancelling' && pushed != 'stuck') {
            _stopFollowUp = true;
            unawaited(_requestStop());
          }
          notifyListeners();
          return;
        }
        // Nothing was left to stop and no answer is coming: the turn is over, nobody waits an event.
        _settleTurn(stopReason: 'cancelled');
      } else if (turn == 'stuck') {
        _escalateStop();
      }
      notifyListeners();
    } on PlatformException catch (exception) {
      // Not acknowledged as stopped: the approvals are untouched, and the failure says why.
      if (!mine()) return;
      transcript.addNotice(
        'error',
        _failureText(AgyFailure(code: exception.code, message: exception.message), AgyText.failedTitle),
      );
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

  /// The acked spelling, for a caller that names the act rather than the outcome.
  Future<List<AgyPermissionEvent>> cancelPendingPermissions(String notice) =>
      clearPendingPermissions(notice, tellAgent: true);

  /// True when this request is gone: cancelled with an acknowledgment, or already let go by the
  /// agent. False means the card stays — the person may still answer it.
  Future<bool> _cancelOne(AgyPermissionEvent request) async {
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('answer', <String, Object?>{
          'requestId': request.requestId,
          'optionId': null,
          'generation': request.generation ?? _generation,
        }),
      );
      if (result.ok || _permissionTerminal(result.error?.code ?? '')) {
        _permissions.remove(request.requestId);
        _rearmPermissionTimer();
        return true;
      }
      return false;
    } on PlatformException {
      // The channel is gone or refused: nothing was cancelled, so nothing is hidden.
      return false;
    }
  }

  /// Answers exactly one request — the one the person clicked — with exactly one
  /// option id.
  ///
  /// `allow_always` / `reject_always` never reach this page: only
  /// [AgyPermissionEvent.allowOnce] and [AgyPermissionEvent.rejectOnce] are relayed,
  /// and the host repeats that check. A request the queue no longer holds is left
  /// alone, so a late tap can never answer a newer prompt, and confirming one request
  /// never touches another.
  Future<bool> answerRequest(String requestId, String optionId) async {
    final AgyPendingPermission? entry = _permissions.entry(requestId);
    if (entry == null || optionId.isEmpty) return false;
    final AgyPermissionEvent request = entry.request;
    final bool oneTime = request.options.any(
      (AgyPermissionOption option) =>
          option.optionId == optionId &&
          (option.kind == AgyPermissionKind.allowOnce || option.kind == AgyPermissionKind.rejectOnce),
    );
    // Never relay an "always" option, even if a caller handed us its id.
    if (!oneTime) return false;
    // Exactly the clicked request leaves the queue, and only as it goes out.
    _permissions.remove(requestId);
    _rearmPermissionTimer();
    if (request.toolCallId != null) transcript.markToolRunning(request.toolCallId!);
    notifyListeners();
    // The answer is on the wire; an epoch change below means this card belongs to a conversation
    // nobody is looking at any more, so a failure must not put it back into the new turn's queue.
    final int stamp = _generation;
    try {
      final AgyCallResult result = AgyCallResult.from(
        await transport.call('answer', <String, Object?>{
          'requestId': request.requestId,
          'optionId': optionId,
          'generation': request.generation ?? _generation,
        }),
      );
      if (!result.ok) {
        if (_generation != stamp) return false;
        _settleFailedAnswer(entry, result.error);
        return false;
      }
      return true;
    } on PlatformException catch (exception) {
      if (_generation != stamp) return false;
      _settleFailedAnswer(entry, AgyFailure(code: exception.code, message: exception.message));
      return false;
    }
  }

  /// The oldest pending request, answered with [optionId].
  ///
  /// Kept for a single-card caller. The page uses [answerRequest], so the request a
  /// click came from is the one that gets answered.
  Future<void> answer(String optionId) async {
    final AgyPermissionEvent? oldest = _permissions.oldest;
    if (oldest == null) return;
    await answerRequest(oldest.requestId, optionId);
  }

  /// A refused answer: a terminal code drops that request for good (the agent or the
  /// app already let it go, so a key could only ever fail), anything else puts it back
  /// where it was — not at the end — because the person still owns that prompt.
  void _settleFailedAnswer(AgyPendingPermission entry, AgyFailure? failure) {
    if (_permissionTerminal(failure?.code ?? '')) {
      transcript.addNotice('error', AgyText.permissionExpiredNotice);
    } else {
      _permissions.restore(entry);
      _rearmPermissionTimer();
    }
    transcript.addNotice('error', _failureText(failure, AgyText.failedTitle));
    notifyListeners();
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
        // The host repeats the id the request was published with, so this is about
        // exactly one entry. A notice for an id this page never held is about a card
        // that is already gone; it must not clear the ones still pending.
        if (_permissions.remove(expired.requestId) == null) return;
        _rearmPermissionTimer();
        transcript.addNotice('error', AgyText.permissionExpiredNotice);
        notifyListeners();
      case AgyPermissionEvent permission:
        // ACP never promised one prompt at a time: each request keeps its own id, its
        // own deadline and its own answer, and every one of them is kept here.
        if (_permissions.add(permission) == null) {
          // An id-less request could never be answered (the host checks the id it
          // minted), and one already past its deadline must not become a clickable
          // key. Neither is shown, and neither is answered on its own.
          return;
        }
        if (permission.toolCallId != null) transcript.markToolAwaiting(permission.toolCallId!);
        _rearmPermissionTimer();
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
        _hostTurnState = state;
        if (state == 'prompting') _promptingSeen = true;
        if (!_turnOpen) {
          // A turn on a host this page only just attached to: adopt it like `status.turn`.
          _adoptHostTurn(state, turnId);
        } else {
          if (turnId != null) _hostTurnId ??= turnId;
          if (state == 'prompting' && _stopping && !_cancelSent) {
            // The stop was asked for before this turn's prompt reached the agent (the host answered
            // `idle` and wrote nothing on the wire). Now that it is really running, the one
            // instruction this turn owes goes out — and `cancelSent` keeps it to exactly one.
            unawaited(_requestStop());
          }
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
        // The bounded content the agent attached: text becomes the row's output, a diff becomes the
        // row's `diffs` metadata (the shared ToolView already draws `{oldText, newText}`). Only what
        // the host forwarded exists here; nothing is re-read from the wire.
        final String text = tool.content.whereType<AgyToolText>().map((AgyToolText piece) => piece.text).join('\n');
        final List<Map<String, Object?>> diffs = tool.content
            .whereType<AgyToolDiff>()
            .map(
              (AgyToolDiff diff) => <String, Object?>{
                if (diff.path.isNotEmpty) 'path': diff.path,
                'oldText': diff.oldText,
                'newText': diff.newText,
                if (diff.truncated) 'truncated': true,
              },
            )
            .toList(growable: false);
        transcript.upsertTool(
          callId: tool.toolCallId,
          name: tool.title,
          arguments: tool.rawInput,
          output: text.isNotEmpty ? text : tool.rawOutput,
          status: _toolStatus(tool.status),
          // ACP's own `kind`: the same fold serves live turns and history replay, so a reopened
          // conversation gets the same labels as the one that produced it.
          kind: tool.toolKind,
          diffs: diffs,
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

  /// Arms one timer for the earliest deadline in the queue.
  ///
  /// The queue is the truth and its earliest deadline is the minimum, so one timer is
  /// enough: when it fires, [_expireOverdue] drops whatever is due and re-arms for the
  /// next one. A request with no published deadline is never expired by this app — the
  /// host still cancels it on its own schedule and says so with its event.
  void _rearmPermissionTimer() {
    _permissionTimer?.cancel();
    _permissionTimer = null;
    if (_disposed) return;
    final int? deadline = _permissions.nextDeadlineMs;
    if (deadline == null) return;
    final int remaining = deadline - DateTime.now().millisecondsSinceEpoch;
    if (remaining <= 0) {
      // Already due: drop it now instead of arming a zero-length timer.
      _expireOverdue();
      return;
    }
    _permissionTimer = Timer(Duration(milliseconds: remaining), _expireOverdue);
  }

  /// Drops every request whose own deadline has passed, says how many went, and arms
  /// the timer for the next deadline.
  ///
  /// A deadline can land between the two reads above, so "nothing was due" is a real
  /// case: it looks again shortly instead of spinning on a zero-length timer.
  void _expireOverdue() {
    _permissionTimer = null;
    if (_disposed) return;
    final List<AgyPendingPermission> gone = _permissions.pruneExpired();
    if (gone.isEmpty) {
      _permissionTimer = Timer(const Duration(milliseconds: 500), _expireOverdue);
      return;
    }
    transcript.addNotice(
      'error',
      gone.length == 1 ? AgyText.permissionExpiredNotice : AgyText.permissionManyExpiredNotice,
    );
    _rearmPermissionTimer();
    notifyListeners();
  }

  /// Empties the pending approvals, with [tellAgent] choosing between the two honest modes.
  ///
  /// `tellAgent: false` — local only, and only for a moment in which those requests are **already**
  /// unanswerable: the acknowledged stop tore the child down, the host cancelled its own table on
  /// the switch (`newSession` / `session/load` → `cancelAllPermissions`), or the foreground gate
  /// already made every answer refuse-able. Nothing is claimed on a guess, and no cancellation is
  /// owed, because the host is the one that ended them.
  ///
  /// `tellAgent: true` — the acked path, and the only one a *request* to cancel may use: each
  /// request is cancelled on the wire with a null option id (never an allow), and its card leaves
  /// only when the host answered for that id — `ok`, or a terminal refusal that proves the agent
  /// already let it go. A refusal this page could still act on keeps the card, at its own place.
  /// [notice] is added only when every card in the snapshot really left, so the page never says
  /// 「已取消」 about a request that is still waiting.
  ///
  /// The snapshot is taken once, so a request that arrives during the loop is never touched: a
  /// fresh prompt cannot be killed by a cancellation that started before it existed.
  Future<List<AgyPermissionEvent>> clearPendingPermissions(
    String notice, {
    bool tellAgent = false,
    Set<String>? only,
  }) async {
    if (!tellAgent) {
      final List<AgyPendingPermission> gone = _permissions.clear();
      _rearmPermissionTimer();
      if (gone.isEmpty) return const <AgyPermissionEvent>[];
      if (notice.isNotEmpty) transcript.addNotice('error', notice);
      notifyListeners();
      return gone.map((AgyPendingPermission entry) => entry.request).toList(growable: false);
    }
    final List<AgyPermissionEvent> snapshot = only == null
        ? _permissions.pending
        : _permissions.pending
              .where((AgyPermissionEvent request) => only.contains(request.requestId))
              .toList(growable: false);
    if (snapshot.isEmpty) return const <AgyPermissionEvent>[];
    final List<AgyPermissionEvent> gone = <AgyPermissionEvent>[];
    for (final AgyPermissionEvent request in snapshot) {
      if (await _cancelOne(request)) gone.add(request);
    }
    if (gone.length == snapshot.length && notice.isNotEmpty) {
      transcript.addNotice('error', notice);
    }
    notifyListeners();
    return gone;
  }

  /// Lifecycle: the surface showing these cards is gone, and nothing may outlive it.
  ///
  /// **Not** the path for a background trip: leaving the app keeps the request (its id, its card and
  /// its deadline) because the host keeps it too, and the foreground gate — not this method — is what
  /// refuses an approval made behind the person's back. A page that is being torn down calls
  /// [cancelPendingPermission] instead, which withdraws the requests **on the wire** and lets each
  /// card leave only once the host acknowledged it.
  ///
  /// This method exists for a surface that is already gone and cannot wait for an acknowledgment: it
  /// removes the cards locally, writes nothing to the agent, and says only "they left the screen".
  void dropPendingPermission() {
    unawaited(clearPendingPermissions(AgyText.permissionDropped));
  }

  /// The page is going away: cancel every card **on the wire**, and let each one leave as it is
  /// acknowledged (the page cannot wait, so the acknowledgment is handled when it arrives).
  ///
  /// Nothing is approved on this path, and a cancellation that is refused leaves the card in the
  /// queue — there is no surface left to draw it on, and the host's own deadline is the backstop.
  void cancelPendingPermission() {
    unawaited(clearPendingPermissions(AgyText.permissionDropped, tellAgent: true));
  }

  /// Codes that prove a request is gone, so the card may leave and the answer may be forgotten.
  ///
  /// `agy_not_foreground` is deliberately **not** one of them: the host refuses that answer with
  /// its foreground gate without writing anything to the agent, so the request is neither answered
  /// nor cancelled — the agent may still be waiting on it. Dropping the card on that code would let
  /// the page claim 「未处理的授权请求已取消」 about a prompt the agent is still blocked on. The card
  /// therefore stays; the host's own expiry is what finally retires it, and a tap after coming back
  /// to the foreground reaches the real terminal answer (`agy_permission_unknown_option`).
  static bool _permissionTerminal(String code) =>
      code == 'agy_permission_stale' ||
      code == 'agy_permission_unknown_option' ||
      code == 'agy_permission_always_refused';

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
    // Whatever the open was doing, it is over: the picker must not keep waiting on it.
    _sessionOpening = false;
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
    _error = AgyText.sessionFailedStage(code: failure?.code ?? 'unknown', childUp: _processUp, resume: resume);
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
