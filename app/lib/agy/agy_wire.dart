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
//                                   loadSession, configOptions, configCategories, timeouts, ...}
//   status()                    -> {ok, state:"stopped|starting|running|stopping|failed",
//                                   generation, sessionId?, pid?, exitCode?, diedAtMs?,
//                                   stopReason?, agent?, stderr?, argv?, ...}
//                                  `failed` = the child ended by itself; `stderr`/`argv` are the
//                                  host's bounded, content-free digests (counts + a fixed
//                                  vocabulary + argv length), never raw lines or a raw command.}
//   start() / stop()            -> {ok, state, error?}
//   newSession({cwd?})          -> {ok, sessionId?, configOptions?, error?}
//   loadSession({sessionId,cwd?}) -> {ok, sessionId?, configOptions?, error?}
//   prompt({sessionId, text})   -> {ok, sessionId?, stopReason?, cancelled?, error?}
//   cancel({sessionId})         -> {ok, cancelled?, turn, turnId, error?}
//                                  `turn` says where the turn stands *after* the instruction:
//                                  "cancelling" = the agent still owes an answer, "idle" = there was
//                                  nothing left to stop, "stuck" = it already ignored one stop.
//                                  The process and the session are untouched by a stop.
//   answer({requestId, optionId, generation}) -> {ok, error?}
//   setConfigOption({sessionId, configId, value})
//                               -> {ok, sessionId?, configId?, configOptions?, error?}
//                                  ACP's `session/set_config_option`. The answer carries the
//                                  session's **complete** selector state, so it is the only thing
//                                  that may change the visible selection; a failure leaves the
//                                  previous value in force and the session untouched.
//
// Events are maps with `type`:
//   state              {type, generation, state, reason?, loadSession?}
//   turn               {type, generation, clientGeneration, sessionId, seq, state, turnId,
//                       stopReason?}
//                       The one turn, as the host can prove it: prompting (a turn began — the id
//                       its settle will carry), cancelling (a session/cancel is on the wire),
//                       stuck (that stop was ignored past the bounded window; nothing is killed)
//                       or idle (over, with the agent's own stopReason when there was one).
//                       `status()` carries the same pair (turn, turnId) so a page that attaches
//                       mid-turn reads the state instead of inferring it.
//   update             {type, generation, clientGeneration, sessionId, seq,
//                       update:{sessionUpdate:"agent_message_chunk", text} |
//                                {sessionUpdate:"tool_call", toolCallId, title, kind, status} |
//                                {sessionUpdate:"config_option_update", configOptions:[...]}}
//   permission         {type, generation, clientGeneration, sessionId, requestId,
//                       toolCall:{toolCallId,title,kind}, options:[{optionId,kind,label}],
//                       expiresAtMs}
//   permission_expired {type, generation, requestId}
//   fault              {type, generation, code, kind, message}
//
// Selectors (`configOptions`) are the ACP `SessionConfigOption` shape, unedited:
//   {id, name, category?, type:"select", description?, currentValue?,
//    options:[{value, name, description?}]}
// `configOptions` being absent (null) means the agent advertised no selector at all — an empty
// list means it sent the field and nothing this app can offer. The two are never conflated here.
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
  const AgyCallResult({
    required this.ok,
    this.sessionId,
    this.stopReason,
    this.error,
    this.configOptions,
    this.configId,
    this.turn,
    this.turnId,
    AgyLoadReplay? replay,
  }) : _replay = replay;

  factory AgyCallResult.from(AgyJson json) {
    final AgyFailure? failure = AgyFailure.from(json['error']);
    return AgyCallResult(
      ok: json['ok'] != false && failure == null,
      sessionId: stringOf(json['sessionId']),
      stopReason: stringOf(json['stopReason']),
      error: failure,
      configOptions: AgyConfigOption.listFrom(json['configOptions']),
      configId: stringOf(json['configId']),
      turn: stringOf(json['turn']),
      turnId: intOf(json['turnId']),
      replay: json['replay'] == null ? null : AgyLoadReplay.from(json['replay']),
    );
  }

  final bool ok;
  final String? sessionId;
  final String? stopReason;
  final AgyFailure? error;

  /// The session's selectors, or **null** when the host carried none: "the agent advertised
  /// nothing" is a different fact from "an empty list", and the page says which.
  final List<AgyConfigOption>? configOptions;

  /// Which selector a `setConfigOption` answer changed, as the host echoed it.
  final String? configId;

  /// What the **turn** is doing after this answer (`idle` / `prompting` / `cancelling` / `stuck`).
  ///
  /// A `cancel` answer carries it, because the answer to a stop is not the end of the turn: the
  /// agent may still owe one. Null means the host/build did not say, and the page then waits for
  /// the `turn` event instead of assuming either way.
  final String? turn;

  /// The host's id for that turn: the same id a later `turn` event carries.
  final int? turnId;

  /// The history a `session/load` replayed, as that load's own answer carried it.
  ///
  /// Null when the answer had no `replay` (an older host): the page then shows an empty
  /// conversation, exactly as before. Never null-vs-empty confusion: see [AgyLoadReplay].
  AgyLoadReplay? get replay => _replay;
  final AgyLoadReplay? _replay;
}

/// The bounded history one `session/load` replayed before it answered.
///
/// ACP replays the conversation as `session/update` notifications **before** the load's response.
/// Those notifications cannot be delivered as live events — this app has not adopted the session
/// yet — so the host buffers them against that one load and returns them here, in arrival order.
///
/// [complete] is a statement about the **transfer**, not about the agent: it is true when nothing
/// had to be dropped by the size bound. It never claims the agent replayed its whole history, and
/// [authority] names exactly what was measured.
class AgyLoadReplay {
  const AgyLoadReplay({
    required this.items,
    required this.complete,
    required this.received,
    required this.dropped,
    required this.permissionsCancelled,
    this.authority,
  });

  factory AgyLoadReplay.from(Object? raw) {
    if (raw is! Map) return const AgyLoadReplay(
      items: <AgyUpdate>[],
      complete: true,
      received: 0,
      dropped: 0,
      permissionsCancelled: 0,
    );
    final List<AgyUpdate> items = <AgyUpdate>[];
    final Object? rawItems = raw['items'];
    if (rawItems is List) {
      for (final Object? entry in rawItems) {
        final AgyUpdate? update = AgyUpdate.parse(AgyJsonOf(entry));
        // A replayed step this build cannot read is skipped, not turned into a fake row.
        if (update != null) items.add(update);
      }
    }
    final Object? received = raw['received'];
    final Object? dropped = raw['dropped'];
    return AgyLoadReplay(
      items: List<AgyUpdate>.unmodifiable(items),
      complete: raw['complete'] != false,
      received: intOf(received) ?? items.length,
      dropped: intOf(dropped) ?? 0,
      permissionsCancelled: intOf(raw['permissionsCancelled']) ?? 0,
      authority: stringOf(raw['authority']),
    );
  }

  final List<AgyUpdate> items;

  /// True when the size bound dropped nothing (see the class note: transfer, not history).
  final bool complete;

  /// Replayed steps the agent sent / how many did not fit the bound.
  final int received;
  final int dropped;

  /// Permission prompts a load refused on the person's behalf (a load asks nothing).
  final int permissionsCancelled;

  /// The host's own word for what this list is.
  final String? authority;

  /// Some of what the agent replayed did not fit: the page says "only the recent part".
  bool get truncated => dropped > 0;
}

/// One selectable value of a session selector (ACP `SessionConfigSelectOption`).
class AgyConfigValue {
  const AgyConfigValue({required this.value, required this.name, this.description});

  final String value;
  final String name;
  final String? description;
}

/// One session selector as the live session advertised it (ACP `SessionConfigOption`).
///
/// This app only understands `select` options: it never advertises ACP's boolean capability, so a
/// `boolean` option is dropped instead of being shown with invented values. [currentValue] is the
/// agent's own value and stays null when it sent none; it is never inferred from [options].
class AgyConfigOption {
  const AgyConfigOption({
    required this.id,
    required this.name,
    required this.type,
    required this.options,
    this.category,
    this.description,
    this.currentValue,
  });

  /// Parses one option; null when it is not a usable `select` with at least one value.
  static AgyConfigOption? from(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    if (stringOf(raw['type']) != 'select') return null;
    final List<AgyConfigValue> values = _values(raw['options']);
    return AgyConfigOption(
      id: id,
      name: stringOf(raw['name']) ?? id,
      type: 'select',
      options: List<AgyConfigValue>.unmodifiable(values),
      category: stringOf(raw['category']),
      description: stringOf(raw['description']),
      currentValue: raw['currentValue'] is String ? raw['currentValue'] as String : null,
    );
  }

  /// The whole list, or **null** when the payload carried no `configOptions` field at all.
  static List<AgyConfigOption>? listFrom(Object? raw) {
    if (raw is! List) return null;
    final List<AgyConfigOption> out = <AgyConfigOption>[];
    for (final Object? entry in raw) {
      final AgyConfigOption? option = from(entry);
      if (option != null) out.add(option);
    }
    return List<AgyConfigOption>.unmodifiable(out);
  }

  /// Flat values, or values nested one level inside ACP `SessionConfigSelectGroup` entries.
  static List<AgyConfigValue> _values(Object? raw) {
    if (raw is! List) return const <AgyConfigValue>[];
    final List<AgyConfigValue> out = <AgyConfigValue>[];
    for (final Object? entry in raw) {
      if (entry is! Map) continue;
      final Object? nested = entry['options'];
      if (nested is List) {
        out.addAll(_values(nested));
        continue;
      }
      final String? value = stringOf(entry['value']);
      if (value == null || value.isEmpty) continue;
      out.add(
        AgyConfigValue(
          value: value,
          name: stringOf(entry['name']) ?? value,
          description: stringOf(entry['description']),
        ),
      );
    }
    return out;
  }

  final String id;
  final String name;
  final String type;
  final List<AgyConfigValue> options;
  final String? category;
  final String? description;
  final String? currentValue;

  /// The advertised value with this id, or null: a value the agent did not list is never sent.
  AgyConfigValue? valueOf(String? id) {
    if (id == null) return null;
    for (final AgyConfigValue value in options) {
      if (value.value == id) return value;
    }
    return null;
  }

  /// The label a person should see for [currentValue], or null when there is no advertised value.
  String? get currentName => valueOf(currentValue)?.name;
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
      case 'turn':
        return AgyTurnEvent(
          generation: generation,
          seq: seq,
          sessionId: sessionId,
          state: stringOf(json['state']) ?? 'unknown',
          turnId: intOf(json['turnId']),
          stopReason: stringOf(json['stopReason']),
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

/// The host's own view of the one turn, as it changes.
///
/// This is state, not a chat row: it answers "is the turn still the agent's?" without claiming
/// anything about the transcript. [AgyTurnEvent.state] is `prompting` (a turn began, [turnId] is the
/// id its settle will carry), `cancelling` (a `session/cancel` is on the wire), `stuck` (the agent
/// ignored that stop past the bounded window) or `idle` (the turn is over, with the agent's own
/// [stopReason] when it gave one).
class AgyTurnEvent extends AgyEvent {
  const AgyTurnEvent({
    required super.generation,
    required super.seq,
    required super.sessionId,
    required this.state,
    this.turnId,
    this.stopReason,
  });

  final String state;
  final int? turnId;
  final String? stopReason;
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
      // Only history replay carries these: a live prompt is the person's own row, added before the
      // request goes out. Reading them keeps the replayed conversation chronological.
      case 'user_message_chunk' || 'userMessageChunk':
        return AgyUserTextUpdate(text: stringOf(json['text']) ?? textOf(json['content']));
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
          content: AgyToolContent.listFrom(json['content']),
        );
      // The agent changed a selector itself. A list that cannot be read is not applied: the
      // selection the page shows stays the last one an answer actually confirmed.
      case 'config_option_update' || 'configOptionsUpdate':
        final List<AgyConfigOption>? options = AgyConfigOption.listFrom(json['configOptions']);
        return options == null ? null : AgyConfigOptionsUpdate(options: options);
      default:
        return null;
    }
  }
}

/// One replayed line of the person's, from `session/load` history.
class AgyUserTextUpdate extends AgyUpdate {
  const AgyUserTextUpdate({required this.text});
  final String text;
}

class AgyTextUpdate extends AgyUpdate {
  const AgyTextUpdate({required this.text});
  final String text;
}

class AgyThinkingUpdate extends AgyUpdate {
  const AgyThinkingUpdate({required this.text});
  final String text;
}

/// ACP `config_option_update`: the session's complete selector state, sent by the agent.
class AgyConfigOptionsUpdate extends AgyUpdate {
  const AgyConfigOptionsUpdate({required this.options});
  final List<AgyConfigOption> options;
}

/// One bounded piece of a tool call's own output: a text block or a diff.
///
/// Only what ACP standardises reaches this type; the host drops anything else, so a renderer never
/// has to guess what an unknown block meant.
sealed class AgyToolContent {
  const AgyToolContent();

  static List<AgyToolContent> listFrom(Object? raw) {
    if (raw is! List) return const <AgyToolContent>[];
    final List<AgyToolContent> out = <AgyToolContent>[];
    for (final Object? entry in raw) {
      if (entry is! Map) continue;
      final String kind = stringOf(entry['kind']) ?? '';
      final bool truncated = entry['truncated'] == true;
      if (kind == 'text') {
        final String? text = stringOf(entry['text']);
        if (text == null || text.isEmpty) continue;
        out.add(AgyToolText(text: text, truncated: truncated));
      } else if (kind == 'diff') {
        final String? newText = stringOf(entry['newText']);
        if (newText == null || newText.isEmpty) continue;
        out.add(
          AgyToolDiff(
            path: stringOf(entry['path']) ?? '',
            oldText: stringOf(entry['oldText']),
            newText: newText,
            truncated: truncated,
          ),
        );
      }
    }
    return List<AgyToolContent>.unmodifiable(out);
  }
}

class AgyToolText extends AgyToolContent {
  const AgyToolText({required this.text, this.truncated = false});
  final String text;
  final bool truncated;
}

class AgyToolDiff extends AgyToolContent {
  const AgyToolDiff({
    required this.path,
    required this.newText,
    this.oldText,
    this.truncated = false,
  });
  final String path;
  final String? oldText;
  final String newText;
  final bool truncated;
}

class AgyToolCallUpdate extends AgyUpdate {
  const AgyToolCallUpdate({
    required this.toolCallId,
    this.title,
    this.toolKind,
    this.status,
    this.rawInput,
    this.rawOutput,
    this.content = const <AgyToolContent>[],
  });

  final String toolCallId;
  final String? title;
  final String? toolKind;
  final String? status;
  final String? rawInput;
  final String? rawOutput;

  /// The bounded output the agent attached, text and diffs only.
  final List<AgyToolContent> content;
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

/// The same conversion, named for the replay parser: one replayed step is a plain map.
AgyJson AgyJsonOf(Object? value) => asJsonOrEmpty(value);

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
