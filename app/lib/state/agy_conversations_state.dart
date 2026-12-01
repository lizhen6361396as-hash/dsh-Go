// The drawer's view of agy's conversations.
//
// The bytes are the device record in `lib/agy/agy_conversations.dart` — the same
// key and row shape the chat page's 「会话」 sheet writes — so switching engines
// never produces a second, differently-shaped list. This controller only adds
// what a widget needs: an async read, a recorded open, and a forget.
//
// It never starts, stops or resumes anything on the host. Opening a row is the
// chat page's (and the controller's) business: agy only advertises session/load
// when its CLI does, and a list that pretends otherwise would be a dead button.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../agy/agy_conversations.dart';

/// The remembered agy conversations, newest first.
final agyConversationsProvider = AsyncNotifierProvider<AgyConversationsController, List<AgyConversation>>(
  AgyConversationsController.new,
);

class AgyConversationsController extends AsyncNotifier<List<AgyConversation>> {
  @override
  Future<List<AgyConversation>> build() => AgyConversations.load();

  /// Re-reads the store: the chat page writes it while the drawer is closed.
  Future<void> refresh() async {
    final List<AgyConversation> rows = await AgyConversations.load();
    if (ref.mounted) state = AsyncData(rows);
  }

  /// Remembers [id] at the front, with the title the person saw first.
  ///
  /// Read-modify-write on the store, not on [state]: this surface's copy may be
  /// older than the last drawer forget, and writing it back would undo that.
  Future<void> remember(String id, {String? title}) async {
    final List<AgyConversation> rows = await AgyConversations.rememberSaved(id, title: title);
    if (ref.mounted) state = AsyncData(rows);
  }

  /// Drops one row from this device — the list entry *and* the transcript copy,
  /// so neither surface lists it again. The agy session itself is the host's:
  /// this only forgets the way back to it.
  Future<void> forget(String id) async {
    await AgyConversations.forget(id);
    await refresh();
  }
}
