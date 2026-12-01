/// Turns Pi RPC session events into chat items.
///
/// Rules come from `docs/json.md`:
/// * `message_update` is delta-only; `text_end`/`toolcall_end` carry the
///   authoritative block content, and `message_end` carries the authoritative
///   message — later records win.
/// * tool lifecycles are correlated by `toolCallId`.
/// * `agent_end` is not the end of the run; `agent_settled` is.
library;

import '../attachments/pi_attachment.dart';
import '../pi_rpc/records.dart';
import 'chat_models.dart';

class ChatReducer {
  ChatTranscript _transcript = const ChatTranscript();
  int _seq = 0;
  int _messageSeq = 0;

  /// contentIndex -> item id, for the assistant message being streamed.
  final Map<int, String> _openBlocks = <int, String>{};

  /// toolCallId -> item id.
  final Map<String, String> _toolItems = <String, String>{};

  /// contentIndex -> accumulated toolcall_delta JSON, for `toolcall_end`
  /// fallback when the stream sends deltas without a complete call.
  final Map<int, String> _toolCallJson = <int, String>{};

  ChatTranscript get transcript => _transcript;

  String _newId(String prefix) => '$prefix-${++_seq}';

  void reset() {
    _transcript = const ChatTranscript();
    _openBlocks.clear();
    _toolItems.clear();
    _toolCallJson.clear();
    _messageSeq = 0;
  }


  void addUserMessage(String text, {List<String> attachments = const <String>[]}) {
    _transcript = _transcript.copyWith(
      items: <ChatItem>[
        ..._transcript.items,
        UserMessageItem(id: _newId('user'), text: text, attachments: attachments),
      ],
    );
  }

  void addNotice(String text, {NoticeKind kind = NoticeKind.info}) {
    _transcript = _transcript.copyWith(
      items: <ChatItem>[
        ..._transcript.items,
        NoticeItem(id: _newId('notice'), text: text, kind: kind),
      ],
      lastError: kind == NoticeKind.error ? text : null,
    );
  }

  void setStreaming(bool value) {
    _transcript = _transcript.copyWith(streaming: value);
  }

  /// Applies one stdout record (a session event; responses are handled by the
  /// client).
  void apply(Map<String, dynamic> record) {
    switch (record['type']) {
      case 'agent_start':
        _messageSeq = 0;
        _openBlocks.clear();
        _transcript = _transcript.copyWith(streaming: true, clearError: true);
      case 'agent_settled':
        final Object? aborted = record['aborted'];
        _transcript = _transcript.copyWith(streaming: false);
        if (aborted == true) addNotice('已中止本次运行');
      case 'message_start':
        _onMessageStart(record);
      case 'message_update':
        _onMessageUpdate(record);
      case 'message_end':
        _onMessageEnd(record);
      case 'tool_execution_start':
        _onToolExecutionStart(record);
      case 'tool_execution_update':
        _onToolExecutionUpdate(record);
      case 'tool_execution_end':
        _onToolExecutionEnd(record);
      case 'compaction_start':
        addNotice('上下文压缩开始（${record['reason'] ?? 'unknown'}）');
      case 'compaction_end':
        addNotice(record['aborted'] == true ? '上下文压缩已中止' : '上下文压缩结束');
      case 'auto_retry_start':
        addNotice(
          '自动重试 ${record['attempt']}/${record['maxAttempts']}：'
          '${record['errorMessage'] ?? ''}',
          kind: NoticeKind.warning,
        );
      case 'auto_retry_end':
        if (record['success'] != true) {
          addNotice(
            '重试失败：${record['finalError'] ?? 'unknown'}',
            kind: NoticeKind.error,
          );
        }
      case 'extension_error':
        addNotice(
          '扩展错误 ${record['extensionPath'] ?? ''}: ${record['error'] ?? ''}',
          kind: NoticeKind.error,
        );
      case 'response':
        if (record['success'] != true) {
          addNotice(
            '${record['command'] ?? 'command'} 失败：${record['error'] ?? ''}',
            kind: NoticeKind.error,
          );
        }
      case 'session_info_changed':
        final Object? name = record['name'];
        if (name is String && name.isNotEmpty) addNotice('会话名：$name');
      case 'bash_execution_update':
        final Object? delta = record['delta'];
        if (delta is String) addNotice(delta.trimRight());
      default:
        // Unknown events are ignored on purpose: the protocol adds events over
        // time and the client must not crash on them.
        break;
    }
  }

  /// Pi's own echo of the user message, checked for a dropped image.
  ///
  /// Pi never rejects an image it cannot deliver: it replaces the pixels with a
  /// placeholder and reports `success: true` for the prompt (`processImage` in
  /// 1.7.0 emits `[Image omitted: …]`, and a model without image input gets
  /// `(image omitted: model does not support images)`). That is exactly the
  /// failure a person must not miss, so it becomes a notice instead of an
  /// attachment that looks delivered.
  void _checkUserImageEcho(Map<String, dynamic> message) {
    final String text = contentToText(message['content']);
    if (text.isEmpty) return;
    if (text.contains(piImageOmittedMarker) || text.contains(piImageUnsupportedMarker)) {
      addNotice(
        'Pi 没有收到图片：它把图片换成了占位文字（本机图像处理失败、或当前模型不支持图片）',
        kind: NoticeKind.warning,
      );
    }
  }

  void _onMessageStart(Map<String, dynamic> record) {
    final Object? message = record['message'];
    if (message is! Map<String, dynamic>) return;
    if (message['role'] != 'assistant') return;
    _messageSeq++;
    _openBlocks.clear();
    _toolCallJson.clear();
  }

  void _onMessageUpdate(Map<String, dynamic> record) {
    final Object? event = record['assistantMessageEvent'];
    if (event is! Map<String, dynamic>) return;
    final Object? contentIndex = event['contentIndex'];
    final int index = contentIndex is int ? contentIndex : 0;

    switch (event['type']) {
      case 'text_start':
        _ensureTextItem(index);
      case 'text_delta':
        final Object? delta = event['delta'];
        if (delta is! String) return;
        _appendText(index, delta);
      case 'text_end':
        _setText(index, contentToText(event['content']), complete: true);
      case 'thinking_start':
        _ensureThinkingItem(index);
      case 'thinking_delta':
        final Object? delta = event['delta'];
        if (delta is! String) return;
        _appendThinking(index, delta);
      case 'thinking_end':
        _setThinking(index, contentToText(event['content']), complete: true);
      case 'toolcall_start':
        final Object? id = event['id'];
        final Object? toolName = event['toolName'];
        _ensureToolItem(
          toolCallId: id is String ? id : 'call-$index',
          toolName: toolName is String ? toolName : 'tool',
        );
      case 'toolcall_delta':
        final Object? delta = event['delta'];
        if (delta is String) {
          _toolCallJson[index] = (_toolCallJson[index] ?? '') + delta;
        }
      case 'toolcall_end':
        final Object? call = event['toolCall'];
        if (call is Map<String, dynamic>) {
          final Object? id = call['id'];
          final Object? name = call['name'] ?? call['toolName'];
          final String toolCallId = id is String ? id : 'call-$index';
          _ensureToolItem(
            toolCallId: toolCallId,
            toolName: name is String ? name : 'tool',
          );
          _updateTool(
            toolCallId,
            argsPreview: previewJson(call['arguments'] ?? call['args']),
          );
        }
      case 'error':
        final Object? error = event['error'];
        addNotice(
          '流式响应出错：${error is String ? error : record['error'] ?? ''}',
          kind: NoticeKind.error,
        );
      default:
        break;
    }
  }

  void _onMessageEnd(Map<String, dynamic> record) {
    final Object? message = record['message'];
    if (message is! Map<String, dynamic>) return;
    if (message['role'] == 'user') {
      _checkUserImageEcho(message);
      return;
    }
    if (message['role'] != 'assistant') return;

    // The completed message is authoritative; fill anything the deltas missed.
    final Object? content = message['content'];
    if (content is List) {
      int index = 0;
      for (final Object? block in content) {
        if (block is! Map<String, dynamic>) {
          index++;
          continue;
        }
        switch (block['type']) {
          case 'text':
            final String text = contentToText(block);
            if (text.isNotEmpty) _setText(index, text, complete: true);
          case 'thinking':
            final String text = contentToText(block);
            if (text.isNotEmpty) _setThinking(index, text, complete: true);
          case 'toolCall':
            final Object? id = block['id'];
            final Object? name = block['name'] ?? block['toolName'];
            final String toolCallId = id is String ? id : 'call-$index';
            _ensureToolItem(
              toolCallId: toolCallId,
              toolName: name is String ? name : 'tool',
            );
            _updateTool(
              toolCallId,
              argsPreview: previewJson(block['arguments'] ?? block['args']),
            );
          default:
            break;
        }
        index++;
      }
    }
    _openBlocks.clear();
  }

  void _onToolExecutionStart(Map<String, dynamic> record) {
    final Object? id = record['toolCallId'];
    final Object? name = record['toolName'];
    if (id is! String) return;
    _ensureToolItem(toolCallId: id, toolName: name is String ? name : 'tool');
    _updateTool(id, argsPreview: previewJson(record['args']));
  }

  void _onToolExecutionUpdate(Map<String, dynamic> record) {
    final Object? id = record['toolCallId'];
    if (id is! String) return;
    // `partialResult` is the latest partial result, not a delta.
    _updateTool(id, output: contentToText(record['partialResult']));
  }

  void _onToolExecutionEnd(Map<String, dynamic> record) {
    final Object? id = record['toolCallId'];
    if (id is! String) return;
    final Object? name = record['toolName'];
    _ensureToolItem(toolCallId: id, toolName: name is String ? name : 'tool');
    final Object? duration = record['durationMs'];
    _updateTool(
      id,
      output: contentToText(record['result']),
      status: record['isError'] == true ? ToolStatus.failed : ToolStatus.ok,
      durationMs: duration is int ? duration : null,
    );
  }

  // --- item plumbing -------------------------------------------------------

  String _ensureTextItem(int index) {
    final String? existing = _openBlocks[index];
    if (existing != null) return existing;
    final String id = _newId('assistant-$_messageSeq-$index');
    _openBlocks[index] = id;
    _transcript = _transcript.copyWith(
      items: <ChatItem>[
        ..._transcript.items,
        AssistantTextItem(id: id, text: '', contentIndex: index),
      ],
    );
    return id;
  }

  String _ensureThinkingItem(int index) {
    final String id = _newId('thinking-$_messageSeq-$index');
    _openBlocks[index] = id;
    _transcript = _transcript.copyWith(
      items: <ChatItem>[
        ..._transcript.items,
        ThinkingItem(id: id, text: ''),
      ],
    );
    return id;
  }

  void _appendText(int index, String delta) {
    final String id = _ensureTextItem(index);
    final List<ChatItem> items = _replaceById(
      id,
      (ChatItem item) => item is AssistantTextItem
          ? item.copyWith(text: item.text + delta)
          : item,
    );
    _transcript = _transcript.copyWith(items: items);
  }

  void _setText(int index, String text, {required bool complete}) {
    final String id = _ensureTextItem(index);
    final List<ChatItem> items = _replaceById(
      id,
      (ChatItem item) => item is AssistantTextItem
          ? item.copyWith(text: text, complete: complete)
          : item,
    );
    _transcript = _transcript.copyWith(items: items);
  }

  void _appendThinking(int index, String delta) {
    final String? id = _openBlocks[index];
    if (id == null) {
      _ensureThinkingItem(index);
      return _appendThinking(index, delta);
    }
    final List<ChatItem> items = _replaceById(
      id,
      (ChatItem item) =>
          item is ThinkingItem ? item.copyWith(text: item.text + delta) : item,
    );
    _transcript = _transcript.copyWith(items: items);
  }

  void _setThinking(int index, String text, {required bool complete}) {
    final String? id = _openBlocks[index];
    if (id == null) {
      _ensureThinkingItem(index);
      return _setThinking(index, text, complete: complete);
    }
    final List<ChatItem> items = _replaceById(
      id,
      (ChatItem item) => item is ThinkingItem
          ? item.copyWith(text: text, complete: complete)
          : item,
    );
    _transcript = _transcript.copyWith(items: items);
  }

  void _ensureToolItem({required String toolCallId, required String toolName}) {
    if (_toolItems.containsKey(toolCallId)) return;
    final String id = _newId('tool-$toolCallId');
    _toolItems[toolCallId] = id;
    _transcript = _transcript.copyWith(
      items: <ChatItem>[
        ..._transcript.items,
        ToolCardItem(id: id, toolName: toolName),
      ],
    );
  }

  void _updateTool(
    String toolCallId, {
    String? argsPreview,
    String? output,
    ToolStatus? status,
    int? durationMs,
  }) {
    final String? id = _toolItems[toolCallId];
    if (id == null) return;
    final List<ChatItem> items = _replaceById(
      id,
      (ChatItem item) => item is ToolCardItem
          ? item.copyWith(
              argsPreview: argsPreview,
              output: output,
              status: status,
              durationMs: durationMs,
            )
          : item,
    );
    _transcript = _transcript.copyWith(items: items);
  }

  List<ChatItem> _replaceById(
    String id,
    ChatItem Function(ChatItem item) update,
  ) => <ChatItem>[
    for (final ChatItem item in _transcript.items)
      if (item.id == id) update(item) else item,
  ];
}
