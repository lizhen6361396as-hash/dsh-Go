/// Chat-level model built from Pi's session events.
library;

enum ToolStatus { running, ok, failed }

sealed class ChatItem {
  const ChatItem({required this.id});

  final String id;
}

class UserMessageItem extends ChatItem {
  const UserMessageItem({required super.id, required this.text, this.attachments = const <String>[]});

  final String text;

  /// What this message carried, by picked name (inline images and staged
  /// files). Empty for a text-only prompt. Display only: the wire form is
  /// `PiPromptPayload`.
  final List<String> attachments;
}

class AssistantTextItem extends ChatItem {
  const AssistantTextItem({
    required super.id,
    required this.text,
    this.complete = false,
    this.contentIndex = 0,
  });

  final String text;
  final bool complete;
  final int contentIndex;

  AssistantTextItem copyWith({String? text, bool? complete}) =>
      AssistantTextItem(
        id: id,
        text: text ?? this.text,
        complete: complete ?? this.complete,
        contentIndex: contentIndex,
      );
}

class ThinkingItem extends ChatItem {
  const ThinkingItem({
    required super.id,
    required this.text,
    this.complete = false,
  });

  final String text;
  final bool complete;

  ThinkingItem copyWith({String? text, bool? complete}) => ThinkingItem(
    id: id,
    text: text ?? this.text,
    complete: complete ?? this.complete,
  );
}

class ToolCardItem extends ChatItem {
  const ToolCardItem({
    required super.id,
    required this.toolName,
    this.argsPreview = '',
    this.output = '',
    this.status = ToolStatus.running,
    this.durationMs,
  });

  final String toolName;
  final String argsPreview;
  final String output;
  final ToolStatus status;
  final int? durationMs;

  ToolCardItem copyWith({
    String? argsPreview,
    String? output,
    ToolStatus? status,
    int? durationMs,
  }) => ToolCardItem(
    id: id,
    toolName: toolName,
    argsPreview: argsPreview ?? this.argsPreview,
    output: output ?? this.output,
    status: status ?? this.status,
    durationMs: durationMs ?? this.durationMs,
  );
}

enum NoticeKind { info, warning, error }

class NoticeItem extends ChatItem {
  const NoticeItem({
    required super.id,
    required this.text,
    this.kind = NoticeKind.info,
  });

  final String text;
  final NoticeKind kind;
}

/// Immutable snapshot the UI renders.
class ChatTranscript {
  const ChatTranscript({
    this.items = const <ChatItem>[],
    this.streaming = false,
    this.lastError,
  });

  final List<ChatItem> items;

  /// True between `agent_start` and `agent_settled`.
  final bool streaming;
  final String? lastError;

  ChatTranscript copyWith({
    List<ChatItem>? items,
    bool? streaming,
    String? lastError,
    bool clearError = false,
  }) => ChatTranscript(
    items: items ?? this.items,
    streaming: streaming ?? this.streaming,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );

  /// Concatenated assistant text, handy for tests and for "copy reply".
  String get assistantText => items
      .whereType<AssistantTextItem>()
      .map((AssistantTextItem item) => item.text)
      .join();

  List<ToolCardItem> get toolCards => items.whereType<ToolCardItem>().toList();
}
