/// Minimal, real Pi RPC client.
///
/// Responsibilities kept deliberately small:
/// * write one JSON command per LF-terminated line,
/// * correlate `response` records to commands by `id` (never by order),
/// * forward every non-response record as a session event,
/// * surface stderr, transport death, parse failures and timeouts as errors.
library;

import 'dart:async';
import 'dart:convert';

import '../chat/pi_models.dart';
import 'prompt_payload.dart';
import 'records.dart';
import 'transport.dart';

class PiRpcClient {
  PiRpcClient(
    this.transport, {
    this.defaultTimeout = const Duration(seconds: 20),
  }) {
    _lineSub = transport.lines.listen(
      _onLine,
      onError: (Object error) => _protocolErrors.add('transport: $error'),
      onDone: _onTransportDone,
      cancelOnError: false,
    );
    _stderrSub = transport.stderrLines.listen(
      (String line) => _stderr.add(line),
      onError: (Object error) => _stderr.add('stderr stream: $error'),
      cancelOnError: false,
    );
  }

  final PiTransport transport;
  final Duration defaultTimeout;

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<String> _stderr = StreamController<String>.broadcast();
  final StreamController<String> _protocolErrors =
      StreamController<String>.broadcast();

  final Map<String, Completer<PiResponse>> _pending =
      <String, Completer<PiResponse>>{};

  late final StreamSubscription<String> _lineSub;
  late final StreamSubscription<String> _stderrSub;

  int _sequence = 0;
  bool _closed = false;

  /// Session events: `agent_start`, `message_update`, `tool_execution_end`, ...
  Stream<Map<String, dynamic>> get events => _events.stream;

  /// Raw stderr lines from Pi; diagnostics only.
  Stream<String> get stderr => _stderr.stream;

  /// Framing/parse problems and transport failures.
  Stream<String> get protocolErrors => _protocolErrors.stream;

  /// Number of commands awaiting a response. Exposed for tests.
  int get pendingCount => _pending.length;

  String nextId([String prefix = 'req']) => '$prefix-${++_sequence}';

  void _onLine(String line) {
    late final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException catch (error) {
      _protocolErrors.add('bad JSON record: ${error.message}');
      return;
    }
    if (decoded is! Map<String, dynamic>) {
      _protocolErrors.add('record is not a JSON object: $line');
      return;
    }
    final PiResponse? response = PiResponse.tryParse(decoded);
    if (response != null) {
      _complete(response);
      return;
    }
    if (!_events.isClosed) _events.add(decoded);
  }

  void _complete(PiResponse response) {
    final String? id = response.id;
    if (id != null) {
      final Completer<PiResponse>? completer = _pending.remove(id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(response);
        return;
      }
    }
    // A response without a matching request: a protocol-level parse failure, or
    // a late answer to a command that already timed out.
    _protocolErrors.add('unmatched response: $response');
    if (!_events.isClosed)
      _events.add(<String, dynamic>{
        'type': 'response',
        'command': response.command,
        'success': response.success,
        if (response.error != null) 'error': response.error,
        if (response.data != null) 'data': response.data,
      });
  }

  void _onTransportDone() {
    for (final MapEntry<String, Completer<PiResponse>> entry
        in _pending.entries) {
      if (!entry.value.isCompleted) {
        entry.value.completeError(
          PiRpcException(
            'transport closed before the response arrived',
            id: entry.key,
          ),
        );
      }
    }
    _pending.clear();
  }

  /// Sends one command and waits for its response.
  ///
  /// Throws [PiRpcException] on timeout, transport failure, or when the
  /// command itself fails (`success: false`).
  Future<PiResponse> send(
    Map<String, dynamic> command, {
    Duration? timeout,
    bool throwOnFailure = true,
  }) async {
    if (_closed || !transport.isRunning) {
      return Future<PiResponse>.error(
        PiRpcException(
          'transport is not running',
          command: '${command['type']}',
        ),
      );
    }
    final String id = command['id'] is String
        ? command['id'] as String
        : nextId('${command['type']}');
    final Map<String, dynamic> payload = <String, dynamic>{
      ...command,
      'id': id,
    };
    final Completer<PiResponse> completer = Completer<PiResponse>();
    // Listened to from the moment it is registered: the write below is awaited,
    // and a transport that dies in that window (a stop during a handover) would
    // otherwise complete this completer with an error nobody is listening to
    // yet — an unhandled async error in the zone, before the caller's own
    // `await` even gets the future. The caller still receives the same error
    // through the chain returned below.
    unawaited(completer.future.then<void>((PiResponse _) {}, onError: (Object _, StackTrace __) {}));
    _pending[id] = completer;

    try {
      // Awaited: an asynchronous bridge failure must fail *this* request now,
      // not leave it to time out (see PiTransport.writeLine).
      await transport.writeLine(jsonEncode(payload));
    } catch (error) {
      _pending.remove(id);
      if (!completer.isCompleted) {
        completer.completeError(
          PiRpcException(
            'write failed: $error',
            command: '${command['type']}',
            id: id,
          ),
        );
      }
      return completer.future;
    }

    final Duration deadline = timeout ?? defaultTimeout;
    return completer.future
        .timeout(
          deadline,
          onTimeout: () {
            _pending.remove(id);
            throw PiRpcException(
              'no response within ${deadline.inMilliseconds}ms',
              command: '${command['type']}',
              id: id,
            );
          },
        )
        .then((PiResponse response) {
          if (throwOnFailure && !response.success) {
            throw PiRpcException(
              response.error ?? 'command failed',
              command: response.command,
              id: response.id,
            );
          }
          return response;
        });
  }

  /// Sends a command and returns its `data` map (empty when absent).
  Future<Map<String, dynamic>> call(
    String type, {
    Map<String, dynamic> fields = const <String, dynamic>{},
    Duration? timeout,
  }) async {
    final PiResponse response = await send(<String, dynamic>{
      'type': type,
      ...fields,
    }, timeout: timeout);
    return response.data ?? <String, dynamic>{};
  }

  Future<PiState> getState({Duration? timeout}) async {
    final Map<String, dynamic> data = await call('get_state', timeout: timeout);
    return PiState.fromJson(data);
  }

  /// Every model Pi's own config offers (`get_available_models`).
  ///
  /// An empty list is a real answer: Pi is up, its config has no model. A
  /// failure throws, so the caller can tell "none" from "could not ask".
  Future<List<PiModel>> getAvailableModels({Duration? timeout}) async {
    final Map<String, dynamic> data = await call(
      'get_available_models',
      timeout: timeout,
    );
    return PiModel.parseList(data['models']);
  }

  /// Switches Pi's session to one model (`set_model`).
  ///
  /// Pi 1.7.0 answers with the full Model object and emits no event for the
  /// change, so the caller must re-read `get_state` to learn the new model.
  Future<PiModel> setModel({
    required String provider,
    required String modelId,
    Duration? timeout,
  }) async {
    final Map<String, dynamic> data = await call(
      'set_model',
      fields: <String, dynamic>{'provider': provider, 'modelId': modelId},
      timeout: timeout,
    );
    // The response is the Model object itself; older shapes nest it.
    final Object? nested = data['model'];
    return PiModel.tryParse(nested is Map<String, dynamic> ? nested : data) ??
        PiModel(provider: provider, id: modelId);
  }

  Future<Map<String, dynamic>> getSessionStats({Duration? timeout}) =>
      call('get_session_stats', timeout: timeout);

  /// Runs a shell command inside Pi's own environment (`bash`).
  ///
  /// Used for one thing only: writing a kept conversation's session file into
  /// the guest filesystem, with `excludeFromContext: true` so the write never
  /// becomes part of the model context. Nothing here reads or writes Pi's
  /// credentials.
  Future<PiBashResult> bash(
    String command, {
    bool excludeFromContext = true,
    Duration? timeout,
  }) async {
    final Map<String, dynamic> data = await call(
      'bash',
      fields: <String, dynamic>{
        'command': command,
        'excludeFromContext': excludeFromContext,
      },
      timeout: timeout,
    );
    return PiBashResult.fromData(data);
  }

  /// Loads a session file into the live session (`switch_session`).
  ///
  /// Verified on the installed Pi 1.7.0: this works even though Pi was started
  /// with `--no-session` — after it, `get_state` reports that file and its
  /// message count, and the next `prompt` is sent to the model *with* those
  /// messages. Pi also appends to that file from then on, so the conversation
  /// keeps persisting on Pi's side too. `data.cancelled` is true when an
  /// extension's `session_before_switch` handler refused the switch.
  Future<bool> switchSession(String sessionPath, {Duration? timeout}) async {
    final Map<String, dynamic> data = await call(
      'switch_session',
      fields: <String, dynamic>{'sessionPath': sessionPath},
      timeout: timeout,
    );
    return data['cancelled'] != true;
  }

  /// Starts a fresh session (`new_session`, Pi 1.7.0 `docs/rpc-commands.md`).
  ///
  /// Pi answers `success: true` with `data.cancelled` — true when an extension's
  /// `session_before_switch` handler refused, and the live session is unchanged
  /// then. Returns false in that case so the caller can keep its own state.
  ///
  /// `switch_session` is deliberately not wrapped: it takes a session *file*
  /// path, and this build starts Pi with `--no-session` (no file is ever
  /// written), so there is nothing to switch to. Resuming a kept conversation
  /// is the app's own store's job (see pi_mode/pi_conversation_store.dart).
  Future<bool> newSession({String? parentSession, Duration? timeout}) async {
    final Map<String, dynamic> data = await call(
      'new_session',
      fields: <String, dynamic>{
        if (parentSession != null) 'parentSession': parentSession,
      },
      timeout: timeout,
    );
    return data['cancelled'] != true;
  }

  /// `data.disposition` is `started`, `queued` or `handled`.
  ///
  /// A success response means the prompt was accepted, not that the run
  /// finished; completion is signalled by `agent_settled` on [events].
  ///
  /// [images] are Pi's own `ImageContent` blocks (`docs/rpc-commands.md`): the
  /// record grows by their base64, which is why the caller budgets them against
  /// the native command cap before asking (see `attachments/pi_attachment.dart`).
  Future<String> prompt(
    String message, {
    List<PiImageContent> images = const <PiImageContent>[],
    String? streamingBehavior,
    Duration? timeout,
  }) async {
    final Map<String, dynamic> data = await call(
      'prompt',
      fields: <String, dynamic>{
        'message': message,
        if (images.isNotEmpty)
          'images': <Map<String, dynamic>>[for (final PiImageContent image in images) image.toJson()],
        if (streamingBehavior != null) 'streamingBehavior': streamingBehavior,
      },
      timeout: timeout,
    );
    final Object? disposition = data['disposition'];
    return disposition is String ? disposition : 'started';
  }

  Future<void> abort({Duration? timeout}) =>
      call('abort', timeout: timeout ?? const Duration(seconds: 30));

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _lineSub.cancel();
    await _stderrSub.cancel();
    _onTransportDone();
    await transport.close();
    if (!_events.isClosed) await _events.close();
    if (!_stderr.isClosed) await _stderr.close();
    if (!_protocolErrors.isClosed) await _protocolErrors.close();
  }
}
