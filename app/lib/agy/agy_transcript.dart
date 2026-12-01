// The agy conversation as chat rows: the same [ChatItem] types the DSH chat
// renders, folded from ACP updates.
//
// Pure Dart so `dart test` can pin the fold without a phone (the UI imports
// this, this imports no Flutter widget).
library;

import 'package:dsh_client/dsh_client.dart';

import 'agy_text.dart';

/// What one agy session has said so far, in the app's own row types.
class AgyTranscript {
  final List<ChatItem> _items = <ChatItem>[];
  final Map<String, int> _toolIndex = <String, int>{};

  int _seq = 0;
  int _assistantSeq = 0;
  int _noticeSeq = 0;
  String? _streamingId;

  List<ChatItem> get items => List<ChatItem>.unmodifiable(_items);

  bool get isEmpty => _items.isEmpty;

  bool get streaming => _streamingId != null;

  void clear() {
    _items.clear();
    _toolIndex.clear();
    _seq = 0;
    _assistantSeq = 0;
    _noticeSeq = 0;
    _streamingId = null;
  }

  /// The person's line, shown as soon as it is sent.
  UserChatItem addUser(String text) {
    final UserChatItem item = UserChatItem(
      seq: _nextSeq(),
      time: DateTime.now(),
      text: text,
      images: const <ImageAttachment>[],
      files: const <FileAttachment>[],
    );
    _items.add(item);
    return item;
  }

  /// Appends one streamed delta, starting the assistant row on the first one.
  void appendText(String delta) {
    if (delta.isEmpty) return;
    final String? id = _streamingId;
    if (id == null) {
      final AssistantChatItem item = AssistantChatItem(
        id: 'a${_assistantSeq++}',
        rowKey: 'a${_assistantSeq - 1}',
        text: delta,
        reasoning: '',
        streaming: true,
      );
      _streamingId = item.id;
      _items.add(item);
      return;
    }
    final int index = _items.indexWhere((ChatItem item) => item is AssistantChatItem && item.id == id);
    if (index < 0) return;
    final AssistantChatItem old = _items[index] as AssistantChatItem;
    _items[index] = AssistantChatItem(
      id: old.id,
      rowKey: old.rowKey,
      text: '${old.text}$delta',
      reasoning: old.reasoning,
      streaming: true,
    );
  }

  /// Reasoning streams into the same assistant row, before/alongside the text.
  void appendThinking(String delta) {
    if (delta.isEmpty) return;
    final String? id = _streamingId;
    if (id == null) {
      final AssistantChatItem item = AssistantChatItem(
        id: 'a${_assistantSeq++}',
        rowKey: 'a${_assistantSeq - 1}',
        text: '',
        reasoning: delta,
        streaming: true,
      );
      _streamingId = item.id;
      _items.add(item);
      return;
    }
    final int index = _items.indexWhere((ChatItem item) => item is AssistantChatItem && item.id == id);
    if (index < 0) return;
    final AssistantChatItem old = _items[index] as AssistantChatItem;
    _items[index] = AssistantChatItem(
      id: old.id,
      rowKey: old.rowKey,
      text: old.text,
      reasoning: '${old.reasoning}$delta',
      streaming: true,
    );
  }

  /// Creates or updates one tool row. A call with no id is ignored: there is
  /// nothing stable to update later.
  void upsertTool({
    required String callId,
    String? name,
    String? arguments,
    String? output,
    ToolStatus? status,
    String? kind,
    List<Map<String, Object?>>? diffs,
  }) {
    if (callId.isEmpty) return;
    // Row metadata, and only metadata: ACP's `toolKind` (read / edit / execute / …) so a renderer can
    // pick its own verb instead of guessing from an English title, and the bounded diffs an edit
    // carried. A later update that omits one keeps the one already stored — nothing is blanked.
    Object? meta;
    if (kind != null || (diffs != null && diffs.isNotEmpty)) {
      meta = <String, Object?>{
        if (kind != null) 'agyKind': kind,
        if (diffs != null && diffs.isNotEmpty) 'diffs': diffs,
      };
    } else {
      meta = null;
    }
    final int? index = _toolIndex[callId];
    if (index == null) {
      _toolIndex[callId] = _items.length;
      _items.add(
        ToolChatItem(
          callId: callId,
          name: name ?? 'tool',
          arguments: arguments ?? '',
          status: status ?? ToolStatus.running,
          resultParts: output == null || output.isEmpty ? const <Part>[] : <Part>[TextPart(output)],
          meta: meta,
        ),
      );
      return;
    }
    final ToolChatItem old = _items[index] as ToolChatItem;
    _items[index] = ToolChatItem(
      callId: old.callId,
      name: name ?? old.name,
      arguments: arguments ?? old.arguments,
      status: status ?? old.status,
      resultParts: output == null ? old.resultParts : (output.isEmpty ? const <Part>[] : <Part>[TextPart(output)]),
      failure: old.failure,
      approvalOutcome: old.approvalOutcome,
      pendingApproval: old.pendingApproval,
      meta: _mergeMeta(old.meta, meta),
    );
  }

  /// The host asked about this call: the row says it is waiting, without
  /// offering any approval control of its own (the card does that once).
  /// Keeps both halves of a tool row's metadata when a later update only carries one of them.
  static Object? _mergeMeta(Object? old, Object? fresh) {
    if (fresh == null) return old;
    if (old is! Map) return fresh;
    return <String, Object?>{...<String, Object?>{for (final MapEntry<Object?, Object?> e in old.entries) '${e.key}': e.value}, ...(fresh as Map<String, Object?>)}
      ..removeWhere((String key, Object? value) => value == null);
  }

  void markToolAwaiting(String callId) => _setToolStatus(callId, ToolStatus.awaitingApproval);

  void markToolRunning(String callId) => _setToolStatus(callId, ToolStatus.running);

  void _setToolStatus(String callId, ToolStatus status) {
    final int? index = _toolIndex[callId];
    if (index == null) return;
    final ToolChatItem old = _items[index] as ToolChatItem;
    if (old.status == status) return;
    _items[index] = ToolChatItem(
      callId: old.callId,
      name: old.name,
      arguments: old.arguments,
      status: status,
      resultParts: old.resultParts,
      failure: old.failure,
      approvalOutcome: old.approvalOutcome,
      pendingApproval: old.pendingApproval,
      meta: old.meta,
    );
  }

  /// The turn is over: stop the streaming reveal and say how it ended.
  void finish({String? stopReason}) {
    final String? id = _streamingId;
    if (id != null) {
      final int index = _items.indexWhere((ChatItem item) => item is AssistantChatItem && item.id == id);
      if (index >= 0) {
        final AssistantChatItem old = _items[index] as AssistantChatItem;
        _items[index] = AssistantChatItem(
          id: old.id,
          rowKey: old.rowKey,
          text: old.text,
          reasoning: old.reasoning,
          streaming: false,
          interrupted: stopReason == 'cancelled',
        );
      }
      _streamingId = null;
    }
    switch (stopReason) {
      case 'cancelled':
        addNotice('aborted', AgyText.turnCancelled);
      case 'max_tokens' || 'max-tokens':
        addNotice('max-tokens', AgyText.turnMaxTokens);
      case 'refusal':
        addNotice('error', AgyText.turnRefused);
    }
  }

  NoticeChatItem addNotice(String kind, String text) {
    final NoticeChatItem item = NoticeChatItem(seq: _nextSeq(), kind: kind, text: text);
    _items.add(item);
    return item;
  }

  int _nextSeq() => ++_seq;
}
