// The device record behind the drawer's agy list: one key the chat page also
// writes (`agy.sessions`), one history document whose ids must not come back
// after a row is forgotten.
//
// Pure store tests: no widgets, no host. What they pin is exactly what the
// drawer would otherwise get wrong silently — a second row shape, a deleted
// conversation reappearing, a title blanked by the next turn.
//
//   flutter test test/agy/agy_conversations_test.dart
library;

import 'dart:convert';

import 'package:dsh_app/agy/agy_conversations.dart';
import 'package:dsh_app/agy/agy_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _listDoc(List<(String, String)> rows) =>
    jsonEncode(<Object?>[
      for (final (String id, String title) in rows) <String, Object?>{'id': id, 'title': title},
    ]);

String _historyDoc(Map<String, String> titles) => jsonEncode(<String, Object?>{
  'v': 1,
  'sessions': <String, Object?>{
    for (final MapEntry<String, String> entry in titles.entries)
      entry.key: <String, Object?>{
        'title': entry.value,
        'at': 1000,
        'rows': <Object?>[
          <String, Object?>{'k': 'u', 't': '${entry.value} asked'},
          <String, Object?>{'k': 'a', 't': '${entry.value} answered'},
        ],
      },
  },
});

void main() {
  test('the list is the page\'s own key and shape, in its order', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('b', 'second'), ('a', 'first')]),
    });
    final List<AgyConversation> rows = await AgyConversations.load();
    expect(rows.map((AgyConversation row) => row.id), <String>['b', 'a']);
    expect(rows.first.title, 'second');

    // Writing it back keeps the encoding the chat page already writes.
    await AgyConversations.save(rows);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('agy.sessions')!), <Object?>[
      <String, Object?>{'id': 'b', 'title': 'second'},
      <String, Object?>{'id': 'a', 'title': 'first'},
    ]);
  });

  test('a session only the history document knows is still listed, and titled', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('b', '')]),
      'agy.history.v1': _historyDoc(<String, String>{'b': 'second', 'a': 'first'}),
    });
    final List<AgyConversation> rows = await AgyConversations.load();
    expect(rows.map((AgyConversation row) => row.id), <String>['b', 'a']);
    // The list had the row but no title; the history copy names it.
    expect(rows.first.title, 'second');
  });

  test('forgetting drops the row from both keys, so it cannot come back', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('b', 'second'), ('a', 'first')]),
      'agy.history.v1': _historyDoc(<String, String>{'b': 'second', 'a': 'first'}),
    });
    await AgyConversations.forget('a');

    final List<AgyConversation> rows = await AgyConversations.load();
    expect(rows.map((AgyConversation row) => row.id), <String>['b']);
    expect(await AgyConversations.rowsOf('a'), isEmpty);
    // The one left keeps its stored lines: forgetting is per conversation.
    expect((await AgyConversations.rowsOf('b')).length, 2);
  });

  test('a surface that read the list before a forget cannot write the row back', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('b', 'second'), ('a', 'first')]),
      'agy.history.v1': _historyDoc(<String, String>{'b': 'second', 'a': 'first'}),
    });
    // An older in-memory copy, as a page holds while the drawer deletes.
    final List<AgyConversation> stale = <AgyConversation>[
      const AgyConversation('b', 'second'),
      const AgyConversation('a', 'first'),
    ];
    expect(AgyConversations.remember(stale, 'b'), contains(const AgyConversation('a', 'first')));

    await AgyConversations.forget('a');
    // The page's next save reads the document first: 'a' stays forgotten.
    final List<AgyConversation> after = await AgyConversations.rememberSaved('b', title: 'second');
    expect(after.map((AgyConversation row) => row.id), <String>['b']);
    expect((await AgyConversations.load()).map((AgyConversation row) => row.id), <String>['b']);
  });

  test('forgetting an inactive conversation then saving another keeps it forgotten', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('live', 'live one'), ('old', 'inactive one')]),
      'agy.history.v1': _historyDoc(<String, String>{'live': 'live one', 'old': 'inactive one'}),
    });
    // The drawer forgets the conversation nobody is looking at...
    await AgyConversations.forget('old');
    // ...and the page then writes the conversation it *is* showing, exactly as
    // `_saveHistory` does (read-modify-write on the document).
    await AgyConversations.putRows(
      'live',
      title: 'live one',
      rows: <AgyHistoryRow>[const AgyHistoryRow('u', 'live one, again')],
    );

    expect((await AgyConversations.load()).map((AgyConversation row) => row.id), <String>['live']);
    expect(await AgyConversations.rowsOf('old'), isEmpty, reason: 'the forgotten copy must not come back');
    expect(await AgyConversations.rowsOf('live'), isNotEmpty);
  });

  test('two read-modify-writes on the same store both land: writers are serialized', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'agy.history.v1': _historyDoc(<String, String>{})});
    // Each call reads the document, changes one entry and writes it back. Without
    // a queue the second write would carry the document it read before the first
    // landed, and one of the two conversations would be lost.
    await Future.wait(<Future<void>>[
      AgyConversations.putRows('x', title: 'x', rows: <AgyHistoryRow>[const AgyHistoryRow('u', 'hi x')]),
      AgyConversations.putRows('y', title: 'y', rows: <AgyHistoryRow>[const AgyHistoryRow('u', 'hi y')]),
      AgyConversations.rememberSaved('x', title: 'x'),
    ]);

    expect(await AgyConversations.rowsOf('x'), isNotEmpty);
    expect(await AgyConversations.rowsOf('y'), isNotEmpty);
    expect((await AgyConversations.load()).map((AgyConversation row) => row.id), containsAll(<String>['x', 'y']));
  });

  test('a queued forget after a save still removes the conversation', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': _listDoc(<(String, String)>[('a', 'first')]),
      'agy.history.v1': _historyDoc(<String, String>{'a': 'first'}),
    });
    // The page's save and the drawer's forget race; the queue decides the order
    // they were submitted in, and the forget is last.
    await Future.wait(<Future<void>>[
      AgyConversations.rememberSaved('a', title: 'first'),
      AgyConversations.forget('a'),
    ]);

    expect(await AgyConversations.load(), isEmpty);
    expect(await AgyConversations.rowsOf('a'), isEmpty);
  });

  test('remember moves a conversation to the front and keeps its title', () async {
    final List<AgyConversation> rows = <AgyConversation>[
      const AgyConversation('b', 'second'),
      const AgyConversation('a', 'first'),
    ];
    final List<AgyConversation> next = AgyConversations.remember(rows, 'a');
    expect(next.map((AgyConversation row) => row.id), <String>['a', 'b']);
    expect(next.first.title, 'first', reason: 'a later turn must not blank the title');
  });

  test('the bounded list stays bounded', () async {
    final List<AgyConversation> rows = <AgyConversation>[
      for (int i = 0; i < AgyConversations.limit + 4; i++) AgyConversation('s$i', 'row $i'),
    ];
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AgyConversations.save(rows);
    final List<AgyConversation> kept = await AgyConversations.load();
    expect(kept.length, AgyConversations.limit);
    expect(kept.first.id, 's0');
  });

  test('a broken document is an empty list, never a crash', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'agy.sessions': '{not json',
      'agy.history.v1': '[]',
    });
    expect(await AgyConversations.load(), isEmpty);
    expect(await AgyConversations.rowsOf('a'), isEmpty);
  });

  test('the history document the drawer reads is the page\'s own', () {
    // The key is the page's (`agy_history.dart`), not a second copy: one
    // document, two readers.
    expect(AgyHistory.storageKey, 'agy.history.v1');
    expect(AgyConversations.storageKey, 'agy.sessions');
  });
}
