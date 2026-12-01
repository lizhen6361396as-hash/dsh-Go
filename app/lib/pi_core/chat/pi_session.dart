/// Glue between the RPC client and the reducer: one chat session.
///
/// Pure Dart on purpose (no Flutter imports) so the whole path
/// transport -> client -> reducer can be tested with `dart test`, against both
/// the real `pi --mode rpc` process and the deterministic fake server.
library;

import 'dart:async';

import '../pi_rpc/pi_rpc_client.dart';
import '../pi_rpc/records.dart';
import '../pi_rpc/transport.dart';
import 'chat_models.dart';
import 'chat_reducer.dart';
import 'pi_models.dart';

class PiSession {
  PiSession(this.client, {String origin = ''})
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
  }) async {
    // Bounded on purpose: a list read that hangs is a picker state, never a
    // stuck startup.
    final PiRpcClient client = PiRpcClient(transport, defaultTimeout: timeout);
    final PiSession session = PiSession(client, origin: transport.description);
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
  Future<void> send(String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _reducer.addUserMessage(trimmed);
    _emit();
    try {
      await client.prompt(
        trimmed,
        streamingBehavior: transcript.streaming ? 'steer' : null,
      );
    } catch (error) {
      _reducer.addNotice('发送失败：$error', kind: NoticeKind.error);
      _emit();
    }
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
    final bool started = await client.newSession();
    if (!started) return false;
    _reducer.reset();
    _emit();
    await refreshState();
    return true;
  }

  /// Loads a session file into this live session (`switch_session`).
  ///
  /// Verified on Pi 1.7.0: this works under `--no-session`, and afterwards
  /// `get_state` reports the file and its message count — Pi's own context now
  /// holds those messages, so the next prompt goes out with them. Pi emits no
  /// events for a loaded session, so the rows on screen stay the app's copy and
  /// only `get_state` is re-read.
  Future<bool> switchToSessionFile(String path) async {
    final bool switched = await client.switchSession(path);
    if (!switched) return false;
    await refreshState();
    return true;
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
