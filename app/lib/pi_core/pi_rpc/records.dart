/// Wire records of Pi's RPC mode (`pi --mode rpc`).
///
/// Shapes follow the installed package docs:
/// `@earendil-works/pi-coding-agent/docs/rpc.md`,
/// `docs/rpc-commands.md` and `docs/json.md`.
library;

import '../chat/pi_models.dart';

/// The answer to one `bash` command (`docs/rpc-commands.md` §Bash).
class PiBashResult {
  const PiBashResult({required this.output, required this.exitCode, this.truncated = false});

  final String output;
  final int exitCode;
  final bool truncated;

  bool get ok => exitCode == 0 && !truncated;

  static PiBashResult fromData(Map<String, dynamic> data) => PiBashResult(
    output: data['output'] is String ? data['output'] as String : '',
    exitCode: data['exitCode'] is int ? data['exitCode'] as int : -1,
    truncated: data['truncated'] == true,
  );
}

/// One `response` record: the answer to exactly one command.
class PiResponse {
  const PiResponse({
    required this.command,
    required this.success,
    this.id,
    this.data,
    this.error,
  });

  /// `id` is null for a protocol-level parse failure, which Pi reports without
  /// an id.
  final String? id;
  final String command;
  final bool success;
  final Map<String, dynamic>? data;
  final String? error;

  static PiResponse? tryParse(Map<String, dynamic> json) {
    if (json['type'] != 'response') return null;
    final Object? command = json['command'];
    if (command is! String) return null;
    final Object? id = json['id'];
    final Object? data = json['data'];
    final Object? error = json['error'];
    return PiResponse(
      id: id is String ? id : null,
      command: command,
      success: json['success'] == true,
      data: data is Map<String, dynamic> ? data : null,
      error: error is String ? error : null,
    );
  }

  @override
  String toString() =>
      'PiResponse(id: $id, command: $command, success: $success'
      '${error == null ? '' : ', error: $error'})';
}

/// Thrown when a command fails, times out, or the transport is gone.
class PiRpcException implements Exception {
  PiRpcException(this.message, {this.command, this.id});

  final String message;
  final String? command;
  final String? id;

  @override
  String toString() =>
      'PiRpcException($message${command == null ? '' : ', command: $command'}'
      '${id == null ? '' : ', id: $id'})';
}

/// The `get_state` payload, narrowed to the fields this prototype displays.
class PiState {
  const PiState({
    required this.raw,
    this.model,
    this.modelName,
    this.modelProvider,
    this.thinkingLevel,
    this.isStreaming = false,
    this.isCompacting = false,
    this.sessionId,
    this.sessionName,
    this.sessionFile,
    this.messageCount = 0,
  });

  factory PiState.fromJson(Map<String, dynamic> json) {
    final Object? model = json['model'];
    final PiModel? selected = PiModel.tryParse(model);
    String? modelName;
    String? modelProvider;
    if (model is Map<String, dynamic>) {
      final Object? name = model['name'] ?? model['id'];
      final Object? provider = model['provider'];
      if (name is String && name.isNotEmpty && name != 'unknown') {
        modelName = name;
      }
      if (provider is String && provider.isNotEmpty && provider != 'unknown') {
        modelProvider = provider;
      }
    }
    final Object? thinking = json['thinkingLevel'];
    final Object? count = json['messageCount'];
    return PiState(
      raw: json,
      model: selected,
      modelName: modelName,
      modelProvider: modelProvider,
      thinkingLevel: thinking is String ? thinking : null,
      isStreaming: json['isStreaming'] == true,
      isCompacting: json['isCompacting'] == true,
      sessionId: json['sessionId'] is String
          ? json['sessionId'] as String
          : null,
      sessionName: json['sessionName'] is String
          ? json['sessionName'] as String
          : null,
      sessionFile: json['sessionFile'] is String
          ? json['sessionFile'] as String
          : null,
      messageCount: count is int ? count : 0,
    );
  }

  final Map<String, dynamic> raw;

  /// Pi's selected model, or null when it has none (Pi omits `model` then).
  final PiModel? model;
  final String? modelName;
  final String? modelProvider;
  final String? thinkingLevel;
  final bool isStreaming;
  final bool isCompacting;
  final String? sessionId;
  final String? sessionName;
  final String? sessionFile;
  final int messageCount;

  /// A short label for the status bar; `unknown` means Pi has no model yet.
  String get modelLabel {
    if (modelName == null) return '未配置模型';
    return modelProvider == null ? modelName! : '$modelProvider/$modelName';
  }
}

/// Record families that arrive on stdout.
enum PiRecordKind {
  /// `{"type":"response", ...}` — answer to one command.
  response,

  /// `agent_start`, `message_update`, `tool_execution_end`, ...
  sessionEvent,

  /// RPC extension UI subprotocol (`extension_ui_request`).
  extensionUi,

  /// Anything this client does not model yet; surfaced for diagnostics.
  unknown,
}

PiRecordKind classifyRecord(Map<String, dynamic> json) {
  final Object? type = json['type'];
  if (type == 'response') return PiRecordKind.response;
  if (type is! String) return PiRecordKind.unknown;
  if (type.startsWith('extension_ui')) return PiRecordKind.extensionUi;
  return PiRecordKind.sessionEvent;
}

/// Pulls displayable text out of a Pi `content` value.
///
/// A content value is a string or a list of blocks like
/// `{"type":"text","text":"..."}`, `{"type":"toolCall", ...}`.
String contentToText(Object? content) {
  if (content == null) return '';
  if (content is String) return content;
  if (content is Map<String, dynamic>) {
    final Object? text = content['text'];
    if (text is String) return text;
    final Object? nested = content['content'];
    if (nested != null) return contentToText(nested);
    return '';
  }
  if (content is List) {
    final List<String> parts = <String>[];
    for (final Object? block in content) {
      if (block is String) {
        parts.add(block);
      } else if (block is Map<String, dynamic>) {
        final Object? text = block['text'];
        if (text is String) parts.add(text);
      }
    }
    return parts.join();
  }
  return content.toString();
}

/// A compact one-line preview of tool arguments for the collapsed card.
String previewJson(Object? value, {int maxLength = 120}) {
  if (value == null) return '';
  String text;
  if (value is String) {
    text = value;
  } else if (value is Map<String, dynamic>) {
    final List<String> parts = <String>[];
    value.forEach((String key, Object? entry) {
      final String rendered = entry is String ? entry : '$entry';
      parts.add('$key: $rendered');
    });
    text = parts.join('  ');
  } else {
    text = value.toString();
  }
  text = text.replaceAll('\n', ' ');
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength)}…';
}
