/// Glue between the RPC client and the reducer: one chat session.
///
/// Pure Dart on purpose (no Flutter imports) so the whole path
/// transport -> client -> reducer can be tested with `dart test`, against both
/// the real `pi --mode rpc` process and the deterministic fake server.
library;

import 'dart:async';

import '../attachments/pi_attachment.dart';
import '../attachments/pi_attachment_host.dart';
import '../pi_rpc/pi_rpc_client.dart';
import '../pi_rpc/prompt_payload.dart';
import '../pi_rpc/records.dart';
import '../pi_rpc/transport.dart';
import 'chat_models.dart';
import 'chat_reducer.dart';
import 'pi_models.dart';

/// How a conversation handover ended ([PiSession.switchToSessionFile]).
///
/// The three non-`loaded` endings are deliberately distinct: a refusal costs
/// nothing and sending continues, while an unverified or unanswered switch means
/// the native conversation is unknown and sending must stop until recovery.
enum PiSwitchOutcome {
  /// Pi confirmed the switch and reports the messages it loaded.
  loaded,

  /// Pi confirmed the switch but reports an empty session: it may not have read
  /// the file it was given (measured on Pi 1.7.0). Not a refusal — the native
  /// state is unknown.
  unverified,

  /// Pi refused (an extension cancelled it, or the command failed): the native
  /// conversation is exactly what it was.
  refused,

  /// No answer at all (a timeout, a transport that died): the native state is
  /// unknown.
  unknown,
}

class PiSession {
  PiSession(this.client, {String origin = '', this.attachmentHost, this.attachmentScope = ''})
    : origin = origin,
      _reducer = ChatReducer() {
    _eventSub = client.events.listen(_onEvent);
    _errorSub = client.protocolErrors.listen(_onProtocolError);
  }

  /// Connects over [transport] and reads `get_state` once.
  ///
  /// A failed `get_state` is not fatal: the session stays usable and the reason
  /// is surfaced, because Pi answers commands even when no model is configured.
  static Future<PiSession> connect(
    PiTransport transport, {
    Duration timeout = const Duration(seconds: 20),
    PiAttachmentHost? attachmentHost,
    String attachmentScope = '',
  }) async {
    // Bounded on purpose: a list read that hangs is a picker state, never a
    // stuck startup.
    final PiRpcClient client = PiRpcClient(transport, defaultTimeout: timeout);
    final PiSession session = PiSession(
      client,
      origin: transport.description,
      attachmentHost: attachmentHost,
      attachmentScope: attachmentScope,
    );
    await session.refreshState();
    // The handshake is `get_state`: the session is usable the moment that
    // answered. The model list is read *after* it, off the connect path and
    // bounded, so a slow or failing `get_available_models` can never delay
    // "Pi is online" — it only fills (or fails) the picker.
    unawaited(session.loadModels(timeout: modelListTimeout));
    return session;
  }

  final PiRpcClient client;
  final String origin;

  /// Staging for attachments, when the host has a bridge for it. Null means
  /// this build can send text only, and an attachment is reported as such
  /// instead of being dropped silently.
  final PiAttachmentHost? attachmentHost;

  /// The conversation this session stages files under (see
  /// `piAttachmentScope`). Per conversation, so two conversations — or two
  /// masters — never share a directory and can never prune each other's files.
  final String attachmentScope;

  /// Prompts this session has sent: each gets its own request directory, so a
  /// follow-on prompt cannot overwrite a file an earlier one still names.
  int _attachmentRequests = 0;

  /// Requests Pi has not settled yet. Pi queues prompts (`steer`), so more than
  /// one can be running, and every one of them may still read its files: they are
  /// protected by name when a later stage prunes, not merely "newest".
  final Set<String> _inFlight = <String>{};

  /// Sends are serialised: plan, stage and dispatch for one prompt finish before
  /// the next starts, so two prompts can never interleave their staging or prune
  /// each other's directory while the other is mid-write.
  Future<void> _sendChain = Future<void>.value();

  /// Requests still in flight (for diagnostics and tests).
  List<String> get inFlightRequests => List<String>.unmodifiable(_inFlight);
  final ChatReducer _reducer;
  final StreamController<ChatTranscript> _changes =
      StreamController<ChatTranscript>.broadcast();

  late final StreamSubscription<Map<String, dynamic>> _eventSub;
  late final StreamSubscription<String> _errorSub;

  /// How long the model list may take before it counts as unreadable.
  static const Duration modelListTimeout = Duration(seconds: 8);

  PiState? _state;
  String? _lastStateError;
  List<PiModel> _models = const <PiModel>[];
  String? _modelsError;
  bool _modelsLoaded = false;
  final Completer<void> _modelsSettled = Completer<void>();
  final List<String> _diagnostics = <String>[];
  bool _disposed = false;

  /// True from the moment this session is handed another conversation until the
  /// handover ends: records that still arrive belong to the previous one and are
  /// dropped instead of drawn (see [_onEvent]).
  ///
  /// A reducer reset alone cannot do this: `new_session`/`switch_session` are
  /// RPC round-trips, and the old turn's events can arrive after the app has
  /// already decided to show another conversation. The seal is tied to the
  /// reply, so after it lifts every record belongs to the conversation Pi now
  /// holds.
  ///
  /// Sealing deliberately keeps the rows: a handover that is refused must cost
  /// nothing, so nothing is cleared until [commitConversation].
  bool _sealed = false;

  /// Pi's own conversation may not be the one this app shows: a switch that
  /// timed out, died, or answered success without loading anything. Records are
  /// refused and [send] is refused until [recoverNative] — the app never talks
  /// to a native conversation it cannot vouch for.
  bool _diverged = false;

  /// How many times this session was handed a different conversation. A caller
  /// that awaits a switch can compare it to tell whether anything else switched
  /// meanwhile.
  int _epoch = 0;

  /// True while a handover is open.
  bool get sealed => _sealed;

  /// True when Pi's own conversation cannot be trusted (see [markDiverged]).
  bool get diverged => _diverged;

  /// The conversation handovers this session has seen.
  int get epoch => _epoch;

  ChatTranscript get transcript => _reducer.transcript;
  Stream<ChatTranscript> get changes => _changes.stream;
  PiState? get state => _state;
  String? get lastStateError => _lastStateError;

  /// Pi's own model list, last read. Empty means Pi's config has no model.
  List<PiModel> get models => _models;

  /// Why the last `get_available_models` failed, or null.
  String? get modelsError => _modelsError;

  /// True once a list read came back (success or failure).
  bool get modelsLoaded => _modelsLoaded;

  /// Resolves after the first list read (success or failure). Tests wait on
  /// this instead of sleeping; the app never blocks on it.
  Future<void> get modelsSettled => _modelsSettled.future;

  /// The model Pi says it is using, or null when it has none selected.
  PiModel? get currentModel => _state?.model;
  List<String> get diagnostics => List<String>.unmodifiable(_diagnostics);
  bool get isStreaming => transcript.streaming;

  void _emit() {
    if (!_changes.isClosed) _changes.add(_reducer.transcript);
  }

  void _onEvent(Map<String, dynamic> record) {
    // A conversation this session was just handed is not the one these records
    // were produced for: a delayed event of the previous turn (its text
    // deltas, its tool rows, its settlement) must never be drawn into the rows
    // of the conversation now on screen. See [sealConversation].
    if (_sealed || _diverged) return;
    // A settled run means nothing is reading those staged files any more: the
    // next stage may prune them (it still keeps the newest few).
    if (record['type'] == 'agent_settled') _inFlight.clear();
    _reducer.apply(record);
    _emit();
  }

  void _onProtocolError(String message) {
    _diagnostics.add(message);
    _reducer.addNotice(message, kind: NoticeKind.error);
    _emit();
  }

  Future<void> refreshState() async {
    try {
      _state = await client.getState();
      _lastStateError = null;
    } catch (error) {
      _lastStateError = '$error';
      _diagnostics.add('get_state failed: $error');
      _reducer.addNotice('读取会话状态失败：$error', kind: NoticeKind.warning);
    }
    _emit();
  }

  /// Reads Pi's model list (`get_available_models`).
  ///
  /// Never throws: an unreadable list is a state the picker shows, and
  /// `get_state` may still name a model to send with.
  Future<void> loadModels({Duration? timeout}) async {
    try {
      _models = await client.getAvailableModels(timeout: timeout);
      _modelsError = null;
    } catch (error) {
      _models = const <PiModel>[];
      _modelsError = '$error';
      _diagnostics.add('get_available_models failed: $error');
    } finally {
      _modelsLoaded = true;
      if (!_modelsSettled.isCompleted) _modelsSettled.complete();
    }
    _emit();
  }

  /// Switches Pi's session to [model] (`set_model`) and re-reads the state.
  ///
  /// Throws [PiRpcException] when Pi refuses (a model that is no longer in its
  /// config); the previous model stays selected, because Pi only changes it on
  /// success. Pi emits no event for a model change, so the label is refreshed
  /// from `get_state` rather than assumed from what was sent.
  Future<PiModel> selectModel(PiModel model) async {
    final PiModel confirmed = await client.setModel(provider: model.provider, modelId: model.id);
    await refreshState();
    final PiModel current = _state?.model ?? (confirmed.isUsable ? confirmed : model);
    _diagnostics.add('set_model -> ${current.key}');
    _emit();
    return current;
  }

  /// Sends a prompt; resolves when Pi accepted it, not when the run finished.
  ///
  /// While a run is streaming the prompt is queued with `streamingBehavior:
  /// "steer"`, which is what the protocol requires.
  ///
  /// [attachments] are planned, staged and budgeted here (see
  /// `attachments/pi_attachment.dart`): images ride in the record when they fit
  /// the bridge's cap, files are written into the guest's inbox and named in
  /// the prompt, and anything Pi cannot consume is reported instead of sent.
  /// Returns false when nothing was dispatched (empty text, transport already
  /// gone), so a caller can keep the person's draft exactly as it was.
  Future<bool> send(String text, {List<PiAttachment> attachments = const <PiAttachment>[]}) {
    // Pi's own conversation may not be the one on screen: nothing goes out from
    // here until it is known again (see [markDiverged]).
    if (_diverged) return Future<bool>.value(false);
    final String trimmed = text.trim();
    if (trimmed.isEmpty && attachments.isEmpty) return Future<bool>.value(false);
    if (!client.transport.isRunning) {
      _reducer.addNotice('Pi 已经不在运行，这条没有发出', kind: NoticeKind.error);
      _emit();
      return Future<bool>.value(false);
    }
    // One prompt at a time through the staging path: the next one waits for this
    // one's plan + stage + dispatch, so a stage can never prune a directory that
    // another send is still writing into.
    final Future<bool> next = _sendChain.then((_) => _sendNow(trimmed, attachments));
    _sendChain = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<bool> _sendNow(String trimmed, List<PiAttachment> attachments) async {
    final String request = piAttachmentRequest(
      DateTime.now().millisecondsSinceEpoch,
      ++_attachmentRequests,
    );
    final PiAttachedPrompt attached = await _prepareAttachments(
      trimmed,
      attachments,
      request: request,
    );
    _reducer.addUserMessage(trimmed, attachments: attached.sentNames);
    _emit();
    try {
      _inFlight.add(request);
      await client.prompt(
        attached.payload.message,
        images: attached.payload.images,
        streamingBehavior: transcript.streaming ? 'steer' : null,
      );
      return true;
    } catch (error) {
      _inFlight.remove(request);
      _reducer.addNotice('发送失败：$error', kind: NoticeKind.error);
      _emit();
      return false;
    }
  }

  /// Turns picked files into one payload, staging what has to be staged.
  ///
  /// Every refusal becomes a notice in the transcript before the prompt goes
  /// out, so a person never sees an attachment that quietly did not travel.
  Future<PiAttachedPrompt> _prepareAttachments(
    String text,
    List<PiAttachment> attachments, {
    required String request,
  }) async {
    if (attachments.isEmpty) {
      return PiAttachedPrompt(
        payload: PiPromptPayload(message: text),
        problems: const <PiAttachmentProblem>[],
        sentNames: const <String>[],
      );
    }
    final PiAttachmentHost? host = attachmentHost;
    if (host == null) {
      // No staging seam in this build: say so once, and send the text alone.
      _reducer.addNotice(
        piAttachmentRefusalText(PiAttachmentRefusal.unsupported, count: attachments.length),
        kind: NoticeKind.warning,
      );
      return PiAttachedPrompt(
        payload: PiPromptPayload(message: text),
        problems: <PiAttachmentProblem>[
          for (final PiAttachment attachment in attachments)
            PiAttachmentProblem(attachment.name, PiAttachmentRefusal.unsupported),
        ],
        sentNames: const <String>[],
      );
    }
    PiAttachmentLimits limits;
    try {
      limits = await host.limits();
    } catch (error) {
      _diagnostics.add('caps failed: $error');
      limits = PiAttachmentLimits.fallback;
    }
    final bool acceptsImages = currentModel?.inputs.contains('image') ?? false;
    final PiPromptPlan plan = planPiPrompt(
      text: text,
      attachments: attachments,
      limits: limits,
      modelAcceptsImages: acceptsImages,
    );
    final Map<String, String> stagedPaths = <String, String>{};
    for (final PiAttachment attachment in plan.toStage) {
      try {
        final PiAttachmentStage stage = await host.stage(
          attachment,
          scope: attachmentScope,
          request: request,
          activeRequests: _inFlight.toList(growable: false),
        );
        stagedPaths[attachment.name] = stage.guestPath;
      } catch (error) {
        _diagnostics.add('stage ${attachment.name} failed: $error');
      }
    }
    final ({PiPromptPayload payload, List<PiAttachmentProblem> problems}) built =
        buildPiPrompt(plan, stagedPaths: stagedPaths);
    for (final PiAttachmentProblem problem in built.problems) {
      _reducer.addNotice(
        piAttachmentRefusalText(problem.reason, name: problem.name),
        kind: NoticeKind.warning,
      );
    }
    _diagnostics.add(
      'prompt: ${plan.images.length} inline, ${stagedPaths.length} staged, '
      '${built.problems.length} refused, ${built.payload.wireBytes()} B',
    );
    return PiAttachedPrompt(
      payload: built.payload,
      problems: built.problems,
      sentNames: piSentAttachmentNames(plan, stagedPaths),
    );
  }

  Future<void> abort() async {
    try {
      await client.abort();
    } catch (error) {
      _reducer.addNotice('中止失败：$error', kind: NoticeKind.error);
      _emit();
    }
  }

  /// Starts a fresh Pi session (`new_session`), clearing this transcript.
  ///
  /// Returns false when Pi refused because an extension cancelled the switch:
  /// the live session and its transcript are then untouched, which is what the
  /// controller reports.
  Future<bool> newSession() async {
    sealConversation();
    try {
      final bool started = await client.newSession();
      if (!started) {
        // A definite refusal (an extension cancelled it): the live session and
        // its rows are exactly what they were.
        abortConversation();
        return false;
      }
      commitConversation();
      await refreshState();
      return true;
    } on Object {
      // No answer: whether Pi moved is unknown, so nothing is sent from here.
      markDiverged();
      return false;
    }
  }

  /// Loads a session file into this live session (`switch_session`).
  ///
  /// Verified on Pi 1.7.0: this works under `--no-session`, and afterwards
  /// `get_state` reports the file and its message count — Pi's own context now
  /// holds those messages, so the next prompt goes out with them. Pi emits no
  /// events for a loaded session, so the rows on screen stay the app's copy and
  /// only `get_state` is re-read.
  Future<PiSwitchOutcome> switchToSessionFile(String path) async {
    sealConversation();
    try {
      final bool switched = await client.switchSession(path);
      if (!switched) {
        abortConversation();
        return PiSwitchOutcome.refused;
      }
      await refreshState();
      final int count = _state?.messageCount ?? 0;
      if (count <= 0) {
        // Success, but nothing loaded (measured on Pi 1.7.0 for a path it could
        // not read): the native conversation is not known to hold these rows.
        markDiverged();
        return PiSwitchOutcome.unverified;
      }
      commitConversation();
      return PiSwitchOutcome.loaded;
    } on Object {
      markDiverged();
      return PiSwitchOutcome.unknown;
    }
  }

  /// Seals the rows while another conversation is being handed over: records
  /// that arrive meanwhile are refused, and **nothing is cleared** — a handover
  /// that turns out to be refused must leave the conversation on screen, and its
  /// rows, exactly as they were.
  void sealConversation() {
    _sealed = true;
    _epoch += 1;
  }

  /// The handover landed: the rows of the conversation left behind are not this
  /// one's, so they are dropped here — and only here.
  void commitConversation() {
    _sealed = false;
    _diverged = false;
    _inFlight.clear();
    _reducer.reset();
    _emit();
  }

  /// A definite refusal: Pi did not move, so the rows stay and sending resumes.
  void abortConversation() {
    _sealed = false;
  }

  /// Pi's own conversation cannot be vouched for any more (a switch that timed
  /// out, or a success it cannot confirm). Rows stay on screen as this device's
  /// copy; [send] is refused until [recoverNative].
  void markDiverged() {
    _diverged = true;
  }

  /// The native conversation is known again (a fresh process, a fresh session):
  /// records are drawn and sending resumes.
  void recoverNative() {
    _diverged = false;
    _sealed = false;
  }

  /// Runs one shell command inside Pi's own environment (`bash`).
  Future<PiBashResult> bash(String command, {bool excludeFromContext = true}) =>
      client.bash(command, excludeFromContext: excludeFromContext);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _eventSub.cancel();
    await _errorSub.cancel();
    if (!_modelsSettled.isCompleted) _modelsSettled.complete();
    await client.close();
    if (!_changes.isClosed) await _changes.close();
  }
}
