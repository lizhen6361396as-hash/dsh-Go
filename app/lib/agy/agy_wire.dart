// Antigravity (agy): the typed wire between this Flutter page and the phone's
// Kotlin ACP host.
//
// The channel is deliberately plain maps, not ACP JSON-RPC: Kotlin owns the
// protocol and its parsing (`agy acp`), and this side only names what a chat
// page needs — a session, a prompt, a stop, one explicit permission answer, and
// a stream of updates. Nothing here knows about DSH sessions, model providers
// or subagents.
//
// Channels (agreed with the host):
//   MethodChannel `dsh/agy_acp`
//   EventChannel  `dsh/agy_acp/events`
//
// Methods (the host's typed envelope, `{ok, sessionId?, stopReason?, error?}`):
//   caps()                      -> {protocol, frame, permissions:"explicit",
//                                   options:["allow_once","reject_once"],
//                                   loadSession, timeouts, ...}
//   status()                    -> {ok, state:"stopped|starting|running|stopping|failed",
//                                   generation, sessionId?, pid?, exitCode?, diedAtMs?,
//                                   stopReason?, agent?, stderr?, argv?, ...}
//                                  `failed` = the child ended by itself; `stderr`/`argv` are the
//                                  host's bounded, content-free digests (counts + a fixed
//                                  vocabulary + argv length), never raw lines or a raw command.}
//   start() / stop()            -> {ok, state, error?}
//   newSession({cwd?})          -> {ok, sessionId?, error?}
//   loadSession({sessionId,cwd?}) -> {ok, sessionId?, error?}
//   prompt({sessionId, text})   -> {ok, sessionId?, stopReason?, cancelled?, error?}
//   cancel({sessionId})         -> {ok, cancelled?, error?}
//   answer({requestId, optionId, generation}) -> {ok, error?}
//
// Events are maps with `type`:
//   state              {type, generation, state, reason?, loadSession?}
//   update             {type, generation, clientGeneration, sessionId, seq,
//                       update:{sessionUpdate:"agent_message_chunk", text} |
//                                {sessionUpdate:"tool_call", toolCallId, title, kind, status}}
//   permission         {type, generation, clientGeneration, sessionId, requestId,
//                       toolCall:{toolCallId,title,kind}, options:[{optionId,kind,label}],
//                       expiresAtMs}
//   permission_expired {type, generation, requestId}
//   fault              {type, generation, code, kind, message}
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// One JSON object on the channel.
typedef AgyJson = Map<String, Object?>;

/// What the page talks to. A fake implements this in tests; the real one is
/// [AgyChannelTransport].
abstract interface class AgyTransport {
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]);

  Stream<AgyJson> get events;

  Future<void> dispose();
}

/// The real MethodChannel / EventChannel pair.
class AgyChannelTransport implements AgyTransport {
  AgyChannelTransport({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel(methodChannelName),
      _events = events ?? const EventChannel(eventChannelName);

  static const String methodChannelName = 'dsh/agy_acp';
  static const String eventChannelName = 'dsh/agy_acp/events';

  final MethodChannel _methods;
  final EventChannel _events;
  Stream<AgyJson>? _stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    final Object? raw = await _methods.invokeMethod<Object?>(method, arguments);
    return asJson(raw);
  }

  @override
  Stream<AgyJson> get events =>
      _stream ??= _events.receiveBroadcastStream().map((Object? event) => asJson(event));

  @override
  Future<void> dispose() async {
    _stream = null;
  }

  /// Maps whatever the platform sent onto a plain JSON object. Unknown shapes
  /// become an empty map and are ignored by the event parser instead of
  /// tearing the stream down.
  static AgyJson asJson(Object? raw) {
    if (raw is Map) {
      final AgyJson out = <String, Object?>{};
      for (final entry in raw.entries) {
        out['${entry.key}'] = entry.value;
      }
      return out;
    }
    return <String, Object?>{};
  }
}

/// The result envelope every method answers with.
class AgyCallResult {
  const AgyCallResult({required this.ok, this.sessionId, this.stopReason, this.error});

  factory AgyCallResult.from(AgyJson json) {
    final AgyFailure? failure = AgyFailure.from(json['error']);
    return AgyCallResult(
      ok: json['ok'] != false && failure == null,
      sessionId: stringOf(json['sessionId']),
      stopReason: stringOf(json['stopReason']),
      error: failure,
    );
  }

  final bool ok;
  final String? sessionId;
  final String? stopReason;
  final AgyFailure? error;
}

/// `{code, message, hint?}`: what the host says went wrong.
class AgyFailure {
  const AgyFailure({required this.code, this.message, this.hint});

  static AgyFailure? from(Object? raw) {
    if (raw is Map) {
      final String? code = stringOf(raw['code']);
      final String? message = stringOf(raw['message']);
      final String? hint = stringOf(raw['hint']);
      return AgyFailure(code: code ?? 'unknown', message: message, hint: hint);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return AgyFailure(code: 'unknown', message: raw);
    }
    return null;
  }

  final String code;
  final String? message;
  final String? hint;

  bool get isAuth => code == 'auth_required' || code == 'auth';
}

/// One event from `dsh/agy_acp/events`.
sealed class AgyEvent {
  const AgyEvent({required this.generation, required this.seq, required this.sessionId});

  final int? generation;
  final int? seq;
  final String? sessionId;

  static AgyEvent? parse(AgyJson json) {
    final int? generation = intOf(json['generation']);
    final int? seq = intOf(json['seq']);
    final String? sessionId = stringOf(json['sessionId']);
    switch (stringOf(json['type'])) {
      case 'state':
        return AgyStateEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          state: stringOf(json['state']) ?? 'unknown',
          detail: stringOf(json['detail']),
        );
      case 'update' || 'session_update':
        final AgyUpdate? update = AgyUpdate.parse(asJsonOrEmpty(json['update']));
        return update == null
            ? null
            : AgyUpdateEvent(generation: generation, seq: seq, sessionId: sessionId, update: update);
      case 'permission':
        return AgyPermissionEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          requestId: stringOf(json['requestId']) ?? '',
          toolCallId: stringOf(asJsonOrEmpty(json['toolCall'])['toolCallId']),
          toolName:
              stringOf(json['toolName']) ??
              stringOf(asJsonOrEmpty(json['toolCall'])['title']) ??
              'tool',
          detail: stringOf(json['detail']),
          options: AgyPermissionOption.listFrom(json['options']),
          expiresAtMs: intOf(json['expiresAtMs']),
        );
      case 'permission_expired':
        return AgyPermissionExpiredEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          requestId: stringOf(json['requestId']) ?? '',
        );
      case 'fault':
        return AgyErrorEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          failure: AgyFailure(
            code: stringOf(json['code']) ?? 'fault',
            message: stringOf(json['message']) ?? 'agy 协议层报告了错误',
            hint: null,
          ),
        );
      case 'error':
        return AgyErrorEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          failure: AgyFailure(
            code: stringOf(json['code']) ?? 'io',
            message: stringOf(json['message']),
            hint: stringOf(json['hint']),
          ),
        );
      default:
        return null;
    }
  }
}

class AgyStateEvent extends AgyEvent {
  const AgyStateEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.state,
    this.detail,
  });

  final String state;
  final String? detail;
}

class AgyUpdateEvent extends AgyEvent {
  const AgyUpdateEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.update,
  });

  final AgyUpdate update;
}

class AgyErrorEvent extends AgyEvent {
  const AgyErrorEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.failure,
  });

  final AgyFailure failure;
}

class AgyPermissionEvent extends AgyEvent {
  const AgyPermissionEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.requestId,
    required this.toolName,
    required this.options,
    this.toolCallId,
    this.detail,
    this.expiresAtMs,
  });

  final String requestId;
  final String? toolCallId;
  final String toolName;
  final String? detail;
  final List<AgyPermissionOption> options;
  final int? expiresAtMs;

  /// The one-time choices only. `allow_always` / `reject_always` are never
  /// offered by this page: a permission answer here covers exactly one request.
  AgyPermissionOption? get allowOnce => _first(AgyPermissionKind.allowOnce);
  AgyPermissionOption? get rejectOnce => _first(AgyPermissionKind.rejectOnce);
  bool get hasOneTimeChoice => allowOnce != null || rejectOnce != null;

  AgyPermissionOption? _first(AgyPermissionKind kind) {
    for (final AgyPermissionOption option in options) {
      if (option.kind == kind) return option;
    }
    return null;
  }

  bool expiredAt(DateTime now) {
    final int? deadline = expiresAtMs;
    return deadline != null && now.millisecondsSinceEpoch >= deadline;
  }
}

class AgyPermissionExpiredEvent extends AgyEvent {
  const AgyPermissionExpiredEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.requestId,
  });

  final String requestId;
}

enum AgyPermissionKind { allowOnce, rejectOnce, allowAlways, rejectAlways, unknown }

class AgyPermissionOption {
  const AgyPermissionOption({required this.optionId, required this.kind, this.label});

  static AgyPermissionOption? from(Object? raw) {
    if (raw is! Map) return null;
    final String? id = stringOf(raw['optionId']) ?? stringOf(raw['id']);
    if (id == null || id.isEmpty) return null;
    return AgyPermissionOption(optionId: id, kind: kindOf(stringOf(raw['kind'])), label: stringOf(raw['label']));
  }

  static List<AgyPermissionOption> listFrom(Object? raw) {
    if (raw is! List) return const <AgyPermissionOption>[];
    final List<AgyPermissionOption> out = <AgyPermissionOption>[];
    for (final Object? entry in raw) {
      final AgyPermissionOption? option = from(entry);
      if (option != null) out.add(option);
    }
    return List<AgyPermissionOption>.unmodifiable(out);
  }

  static AgyPermissionKind kindOf(String? raw) => switch (raw) {
    'allow_once' || 'allowOnce' => AgyPermissionKind.allowOnce,
    'reject_once' || 'rejectOnce' || 'deny_once' => AgyPermissionKind.rejectOnce,
    'allow_always' || 'allowAlways' => AgyPermissionKind.allowAlways,
    'reject_always' || 'rejectAlways' || 'deny_always' => AgyPermissionKind.rejectAlways,
    _ => AgyPermissionKind.unknown,
  };

  final String optionId;
  final AgyPermissionKind kind;
  final String? label;
}

/// One `session/update` from ACP, reduced to what a chat row needs.
sealed class AgyUpdate {
  const AgyUpdate();

  static AgyUpdate? parse(AgyJson json) {
    final String? kind = stringOf(json['sessionUpdate']) ?? stringOf(json['session_update']);
    switch (kind) {
      case 'agent_message_chunk' || 'agentMessageChunk':
        return AgyTextUpdate(text: stringOf(json['text']) ?? textOf(json['content']));
      case 'agent_thought_chunk' || 'agentThoughtChunk':
        return AgyThinkingUpdate(text: stringOf(json['text']) ?? textOf(json['content']));
      case 'tool_call' || 'tool_call_update' || 'toolCall' || 'toolCallUpdate':
        return AgyToolCallUpdate(
          toolCallId: stringOf(json['toolCallId']) ?? '',
          title: stringOf(json['title']),
          toolKind: stringOf(json['kind']),
          status: stringOf(json['status']),
          rawInput: jsonOf(json['rawInput']),
          rawOutput: jsonOf(json['rawOutput']),
        );
      default:
        return null;
    }
  }
}

class AgyTextUpdate extends AgyUpdate {
  const AgyTextUpdate({required this.text});
  final String text;
}

class AgyThinkingUpdate extends AgyUpdate {
  const AgyThinkingUpdate({required this.text});
  final String text;
}

class AgyToolCallUpdate extends AgyUpdate {
  const AgyToolCallUpdate({
    required this.toolCallId,
    this.title,
    this.toolKind,
    this.status,
    this.rawInput,
    this.rawOutput,
  });

  final String toolCallId;
  final String? title;
  final String? toolKind;
  final String? status;
  final String? rawInput;
  final String? rawOutput;
}

// ── small converters ─────────────────────────────────────────────────────────

String? stringOf(Object? value) {
  if (value is String) return value;
  if (value is num || value is bool) return '$value';
  return null;
}

int? intOf(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

AgyJson asJsonOrEmpty(Object? value) => value is Map ? AgyChannelTransport.asJson(value) : <String, Object?>{};

String? jsonOf(Object? value) {
  if (value == null) return null;
  if (value is String) return value;
  if (value is Map || value is List) return jsonEncode(value);
  return '$value';
}

/// Text carried by an ACP content object (or a list of them).
String textOf(Object? content) {
  if (content is String) return content;
  if (content is List) return content.map(textOf).join();
  if (content is Map) {
    final Object? text = content['text'];
    if (text is String) return text;
    final Object? nested = content['content'];
    if (nested != null) return textOf(nested);
  }
  return '';
}
