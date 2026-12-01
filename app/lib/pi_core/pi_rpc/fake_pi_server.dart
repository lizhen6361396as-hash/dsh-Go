/// An in-process stand-in for `pi --mode rpc`.
///
/// It speaks the same JSONL protocol: it answers commands with `response`
/// records and replays a fixed event script for `prompt`. This is the
/// deterministic fake stream the prototype uses for the offline demo and for
/// reducer tests — no network, no model, no subprocess.
library;

import 'dart:async';
import 'dart:convert';

import 'transport.dart';

class FakePiServer implements PiTransport {
  FakePiServer({
    required List<Map<String, dynamic>> streamScript,
    Map<String, dynamic>? state,
    Map<String, dynamic>? models,
    this.failModels = false,
    this.cancelNewSession = false,
    this.cancelSwitch = false,
    this.switchUnavailable = false,
    this.switchLoadsNothing = false,
    this.failStageWrites = false,
    this.failStageVerify = false,
    this.home = '/root',
    this.recordDelay = const Duration(milliseconds: 18),
    this.commandDelay = Duration.zero,
  }) : _script = streamScript,
       _state = Map<String, dynamic>.from(state ?? _defaultState()),
       _models = Map<String, dynamic>.from(
         models ?? const <String, dynamic>{'models': <Object>[]},
       );

  /// Answers `get_available_models` with `success: false`, the way a Pi whose
  /// config cannot be read does.
  final bool failModels;

  /// Answers `new_session` with `data.cancelled: true`, the way an extension
  /// that refuses the switch does.
  final bool cancelNewSession;

  /// What `printf %s "$HOME"` answers: Pi's home inside its own environment.
  final String home;

  /// Answers `switch_session` with `data.cancelled: true` (an extension refused
  /// it) — or, when [switchUnavailable], with a failure, the way a missing or
  /// unreadable session file does.
  final bool cancelSwitch;
  final bool switchUnavailable;

  /// Answers `switch_session` with success but an empty session, the way Pi does
  /// for a path it cannot read (measured: success + messageCount 0).
  final bool switchLoadsNothing;

  /// Session files the app wrote through `bash`, as Pi would have parsed them:
  /// path → the messages in the file.
  final Map<String, List<Map<String, dynamic>>> sessionFiles = <String, List<Map<String, dynamic>>>{};

  /// Staged-but-not-renamed files (`<path>.part`), as the shell would hold them.
  final Map<String, String> _parts = <String, String>{};

  /// Directories `mkdir -p` was asked for.
  final Set<String> _directories = <String>{};

  /// What `mkdir -p` created, for tests that check the fixed app-owned path.
  Set<String> get stagedDirectories => Set<String>.unmodifiable(_directories);

  /// An append command fails (a full disk, a killed child).
  final bool failStageWrites;

  /// The verifying rename fails (a short write).
  final bool failStageVerify;

  void _respondBash(Map<String, dynamic> command, {required String output, required int exitCode}) {
    _respond(command, <String, dynamic>{
      'command': 'bash',
      'success': true,
      'data': <String, dynamic>{'output': output, 'exitCode': exitCode, 'cancelled': false, 'truncated': false},
    });
  }

  /// Parses one staged session file into [sessionFiles], as Pi does on load.
  void _storeSession(String path, String jsonl) {
    final List<Map<String, dynamic>> entries = <Map<String, dynamic>>[];
    String? sessionId;
    for (final String line in const LineSplitter().convert(jsonl)) {
      if (line.trim().isEmpty) continue;
      final Object? parsed = jsonDecode(line);
      if (parsed is! Map<String, dynamic>) continue;
      if (parsed['type'] == 'session') {
        sessionId = parsed['id'] as String?;
      } else if (parsed['type'] == 'message' && parsed['message'] is Map<String, dynamic>) {
        entries.add(parsed['message'] as Map<String, dynamic>);
      }
    }
    sessionFiles[path] = entries;
    _sessionIds[path] = sessionId;
  }

  /// The session file the live session is on, if any.
  String? get currentSessionFile => _state['sessionFile'] as String?;

  /// What Pi would send to the model on the next prompt: the loaded session's
  /// messages, plus the prompts accepted since the switch.
  List<Map<String, dynamic>> get contextMessages {
    final String? path = currentSessionFile;
    if (path == null) return <Map<String, dynamic>>[];
    return List<Map<String, dynamic>>.unmodifiable(
      sessionFiles[path] ?? const <Map<String, dynamic>>[],
    );
  }

  int _sessions = 0;

  /// path → the session id its header declared.
  final Map<String, String?> _sessionIds = <String, String?>{};

  final List<Map<String, dynamic>> _script;
  final Map<String, dynamic> _state;
  final Map<String, dynamic> _models;

  /// Delay between replayed records; set to zero in tests.
  final Duration recordDelay;

  /// Delay before a command is answered. A slow staging (a long history written
  /// in chunks) is what opens the window two operations can interleave in.
  final Duration commandDelay;

  final StreamController<String> _lines = StreamController<String>.broadcast(
    sync: true,
  );
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<void> _done = Completer<void>();

  /// Commands received, decoded, in order.
  final List<Map<String, dynamic>> received = <Map<String, dynamic>>[];

  bool _running = true;
  bool _playing = false;

  static Map<String, dynamic> _defaultState() => <String, dynamic>{
    'model': <String, dynamic>{
      'id': 'fake/pi-demo',
      'name': 'pi-demo',
      'provider': 'fake',
    },
    'thinkingLevel': 'off',
    'isStreaming': false,
    'isCompacting': false,
    'steeringMode': 'one-at-a-time',
    'followUpMode': 'one-at-a-time',
    'sessionId': 'fake-session',
    'autoCompactionEnabled': true,
    'messageCount': 0,
    'pendingMessageCount': 0,
  };

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  @override
  Future<void> get done => _done.future;

  @override
  bool get isRunning => _running;

  @override
  String get description => 'fake rpc (${_script.length} scripted records)';

  void _emit(Map<String, dynamic> record) {
    if (_lines.isClosed) return;
    _lines.add(jsonEncode(record));
  }

  /// Pushes one record into the stream by hand: a record that arrives *late*
  /// (the previous turn's last delta, a settlement after the app already moved
  /// to another conversation) is exactly what a barrier has to refuse.
  void emitRecord(Map<String, dynamic> record) => _emit(record);

  void _respond(Map<String, dynamic> command, Map<String, dynamic> body) {
    final Map<String, dynamic> record = <String, dynamic>{
      'type': 'response',
      ...body,
    };
    final Object? id = command['id'];
    if (id is String) record['id'] = id;
    _emit(record);
  }

  /// The configured model with this provider and id, or null.
  Map<String, dynamic>? _findModel(String provider, String modelId) {
    final Object? list = _models['models'];
    if (list is! List) return null;
    for (final Object? entry in list) {
      if (entry is Map<String, dynamic> &&
          entry['provider'] == provider &&
          entry['id'] == modelId) {
        return entry;
      }
    }
    return null;
  }

  /// What `get_available_models` reports; mutable so a test can change it.
  void setModels(List<Map<String, dynamic>> models) {
    _models['models'] = models;
  }

  /// Fails the next [failWrites] writes, the way a bridge whose host died does.
  int failWrites = 0;

  /// Every command line the client tried to write, including failed ones.
  final List<String> attempted = <String>[];

  @override
  Future<void> writeLine(String line) async {
    attempted.add(line);
    if (failWrites > 0) {
      failWrites -= 1;
      throw StateError('fake bridge write failed');
    }
    if (commandDelay > Duration.zero) await Future<void>.delayed(commandDelay);
    _dispatchLine(line);
  }

  void _dispatchLine(String line) {
    if (!_running) return;
    late final Map<String, dynamic> command;
    try {
      final Object? decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) {
        _emit(<String, dynamic>{
          'type': 'response',
          'command': 'parse',
          'success': false,
          'error': 'Failed to parse command: not an object',
        });
        return;
      }
      command = decoded;
    } on FormatException catch (error) {
      _emit(<String, dynamic>{
        'type': 'response',
        'command': 'parse',
        'success': false,
        'error': 'Failed to parse command: ${error.message}',
      });
      return;
    }
    received.add(command);
    _dispatch(command);
  }

  void _dispatch(Map<String, dynamic> command) {
    switch (command['type']) {
      case 'get_state':
        _respond(command, <String, dynamic>{
          'command': 'get_state',
          'success': true,
          'data': _state,
        });
      case 'get_available_models':
        if (failModels) {
          _respond(command, <String, dynamic>{
            'command': 'get_available_models',
            'success': false,
            'error': 'could not read model configuration',
          });
          return;
        }
        _respond(command, <String, dynamic>{
          'command': 'get_available_models',
          'success': true,
          'data': _models,
        });
      case 'bash':
        // The four shapes the app sends: ask for $HOME, start a staged file,
        // append a base64 chunk, then verify the byte count and rename.
        final Object? shell = command['command'];
        final String script = shell is String ? shell : '';
        if (script.contains(r'"$HOME"') && !script.contains('base64')) {
          _respond(command, <String, dynamic>{
            'command': 'bash',
            'success': true,
            'data': <String, dynamic>{'output': home, 'exitCode': 0, 'cancelled': false, 'truncated': false},
          });
          return;
        }
        final RegExp start = RegExp(r'mkdir -p "([^"]+)" && rm -f "([^"]+\.part)"');
        final RegExp append = RegExp(r'''printf '%s' '([A-Za-z0-9+/=]+)' \| base64 -d >> "([^"]+\.part)"''');
        final RegExp finish = RegExp(r'wc -c < "([^"]+\.part)"[\s\S]*?= "(\d+)"[\s\S]*?mv -f "([^"]+\.part)" "([^"]+)"');
        final RegExpMatch? startMatch = start.firstMatch(script);
        final RegExpMatch? appendMatch = append.firstMatch(script);
        final RegExpMatch? finishMatch = finish.firstMatch(script);
        if (startMatch != null) {
          _directories.add(startMatch.group(1)!);
          _parts[startMatch.group(2)!] = '';
          _respondBash(command, output: '', exitCode: 0);
          return;
        }
        if (appendMatch != null) {
          final String part = appendMatch.group(2)!;
          if (failStageWrites) {
            _respondBash(command, output: '', exitCode: 1);
            return;
          }
          _parts[part] = '${_parts[part] ?? ''}${utf8.decode(base64Decode(appendMatch.group(1)!))}';
          _respondBash(command, output: '', exitCode: 0);
          return;
        }
        if (finishMatch != null) {
          final String part = finishMatch.group(1)!;
          final int expected = int.parse(finishMatch.group(2)!);
          final String path = finishMatch.group(4)!;
          final String staged = _parts[part] ?? '';
          final int actual = utf8.encode(staged).length;
          if (actual != expected || failStageVerify) {
            _respondBash(command, output: '', exitCode: 1);
            return;
          }
          _storeSession(path, staged);
          _parts.remove(part);
          _respondBash(command, output: '$actual', exitCode: 0);
          return;
        }
        // Anything else: succeed with no output, as a plain shell would.
        _respondBash(command, output: '', exitCode: 0);
      case 'switch_session':
        if (cancelSwitch) {
          _respond(command, <String, dynamic>{
            'command': 'switch_session',
            'success': true,
            'data': <String, dynamic>{'cancelled': true},
          });
          return;
        }
        final Object? path = command['sessionPath'];
        if (switchUnavailable) {
          _respond(command, <String, dynamic>{
            'command': 'switch_session',
            'success': false,
            'error': 'session switch failed',
          });
          return;
        }
        // Measured on Pi 1.7.0: a path that does not exist is not an error —
        // Pi switches to an empty session and reports success with 0 messages.
        final List<Map<String, dynamic>> file = switchLoadsNothing
            ? const <Map<String, dynamic>>[]
            : ((path is String ? sessionFiles[path] : null) ?? const <Map<String, dynamic>>[]);
        _state['sessionFile'] = path;
        _state['sessionId'] = (path is String ? _sessionIds[path] : null) ?? _state['sessionId'];
        _state['messageCount'] = file.length;
        _respond(command, <String, dynamic>{
          'command': 'switch_session',
          'success': true,
          'data': <String, dynamic>{'cancelled': false},
        });
      case 'new_session':
        // Pi 1.7.0: `success: true` plus `data.cancelled`, which an extension's
        // `session_before_switch` handler sets when it refuses the switch.
        if (cancelNewSession) {
          _respond(command, <String, dynamic>{
            'command': 'new_session',
            'success': true,
            'data': <String, dynamic>{'cancelled': true},
          });
          return;
        }
        _state['sessionId'] = 'fake-session-${++_sessions}';
        _state['messageCount'] = 0;
        _respond(command, <String, dynamic>{
          'command': 'new_session',
          'success': true,
          'data': <String, dynamic>{'cancelled': false},
        });
      case 'get_session_stats':
        _respond(command, <String, dynamic>{
          'command': 'get_session_stats',
          'success': true,
          'data': <String, dynamic>{
            'sessionId': _state['sessionId'],
            'userMessages': 0,
            'assistantMessages': 0,
            'toolCalls': 0,
            'toolResults': 0,
            'totalMessages': _state['messageCount'],
            'tokens': <String, dynamic>{
              'input': 0,
              'output': 0,
              'cacheRead': 0,
              'cacheWrite': 0,
              'total': 0,
            },
            'cost': 0,
          },
        });
      case 'set_model':
        final Object? provider = command['provider'];
        final Object? modelId = command['modelId'];
        if (provider is! String || modelId is! String) {
          _respond(command, <String, dynamic>{
            'command': 'set_model',
            'success': false,
            'error': 'provider and modelId are required',
          });
          return;
        }
        final Map<String, dynamic>? chosen = _findModel(provider, modelId);
        if (chosen == null) {
          _respond(command, <String, dynamic>{
            'command': 'set_model',
            'success': false,
            'error': 'Model not found: $provider/$modelId',
          });
          return;
        }
        // Pi's session now uses it, and `get_state` reports it from then on.
        _state['model'] = chosen;
        _respond(command, <String, dynamic>{
          'command': 'set_model',
          'success': true,
          'data': chosen,
        });
      case 'abort':
        _respond(command, <String, dynamic>{
          'command': 'abort',
          'success': true,
        });
        _emit(<String, dynamic>{'type': 'agent_settled', 'aborted': true});
      case 'prompt':
        final Object? message = command['message'];
        if (message is! String || message.trim().isEmpty) {
          _respond(command, <String, dynamic>{
            'command': 'prompt',
            'success': false,
            'error': 'message is required',
          });
          return;
        }
        if (_state['isStreaming'] == true) {
          if (command['streamingBehavior'] == null) {
            _respond(command, <String, dynamic>{
              'command': 'prompt',
              'success': false,
              'error': 'agent is streaming; specify streamingBehavior',
            });
            return;
          }
          _respond(command, <String, dynamic>{
            'command': 'prompt',
            'success': true,
            'data': <String, dynamic>{'disposition': 'queued'},
          });
          return;
        }
        _respond(command, <String, dynamic>{
          'command': 'prompt',
          'success': true,
          'data': <String, dynamic>{'disposition': 'started'},
        });
        final String? path = currentSessionFile;
        if (path != null) {
          // A live session with a file keeps the prompt, exactly like Pi: the
          // next request carries the whole session, history included.
          sessionFiles[path] = <Map<String, dynamic>>[
            ...?sessionFiles[path],
            <String, dynamic>{'role': 'user', 'content': message, 'timestamp': 1733234401000},
          ];
          _state['messageCount'] = sessionFiles[path]!.length;
        }
        unawaited(_playRun(message));
      default:
        _respond(command, <String, dynamic>{
          'command': '${command['type']}',
          'success': false,
          'error': 'fake server does not implement ${command['type']}',
        });
    }
  }

  Future<void> _playRun(String prompt) async {
    if (_playing) return;
    _playing = true;
    _state['isStreaming'] = true;
    final Map<String, dynamic> userMessage = <String, dynamic>{
      'role': 'user',
      'content': prompt,
      'timestamp': 1733234401000,
    };
    _emit(<String, dynamic>{'type': 'agent_start'});
    _emit(<String, dynamic>{'type': 'turn_start'});
    _emit(<String, dynamic>{'type': 'message_start', 'message': userMessage});
    _emit(<String, dynamic>{'type': 'message_end', 'message': userMessage});
    for (final Map<String, dynamic> record in _script) {
      if (!_running) break;
      if (recordDelay > Duration.zero) {
        await Future<void>.delayed(recordDelay);
      }
      if (_lines.isClosed) break;
      _emit(record);
      if (record['type'] == 'agent_settled') {
        _state['isStreaming'] = false;
        final Object? count = _state['messageCount'];
        _state['messageCount'] = (count is int ? count : 0) + 2;
      }
    }
    _playing = false;
  }

  @override
  Future<void> close() async {
    _running = false;
    if (!_lines.isClosed) _lines.close();
    if (!_stderr.isClosed) _stderr.close();
    if (!_done.isCompleted) _done.complete();
  }
}
