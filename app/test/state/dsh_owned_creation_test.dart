// SPDX-License-Identifier: AGPL-3.0
// DSH owned creation: one path for the UI, the schedule editor and diagnostics.
//
// The engine may rewrite the requested id, so the id cannot be the only carrier:
// the tag is, and therefore creation must not start unless the tag can be
// recorded. These tests pin the order — readback, index, durable intent, wire,
// tag, clear — and what happens when each step fails.
//
// The tag records *which wire asked for the conversation*. Since v30 there is
// one space, so it no longer hides the conversation from the other wire: a
// `cooperative` tag or a `coop-` id is history, and both wires see it.
//
// Run inside the app tree: `flutter test test/state/dsh_owned_creation_test.dart`
library;

import 'package:dsh_app/state/dsh_owned_creation.dart';
import 'package:dsh_app/state/dsh_scope_ownership.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _host = 'local:phone';

class _ScopeStore implements DshScopeStore {
  _ScopeStore([this.value]);
  String? value;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<bool> write(String raw) async {
    writes++;
    if (failWrites) return false;
    value = raw;
    return true;
  }
}

class _IntentStore implements DshIntentStore {
  _IntentStore([this.value]);
  String? value;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<bool> write(String raw) async {
    writes++;
    if (failWrites) return false;
    value = raw.isEmpty ? null : raw;
    return true;
  }
}

ProviderContainer _container({String? policy = 'cooperative', DshScopeStore? store}) {
  final ProviderContainer container = ProviderContainer(overrides: [
    dshPolicyWireProvider.overrideWithValue(policy),
    if (store != null) dshScopeStoreProvider.overrideWithValue(store),
  ]);
  addTearDown(container.dispose);
  return container;
}

DshOwnedCreator _creator(
  ProviderContainer container, {
  required String? policy,
  DshIntentStore? intents,
}) =>
    DshOwnedCreator(
      index: container.read(dshScopeIndexProvider.notifier),
      intents: intents ?? _IntentStore(),
      policyWire: policy,
      hostKey: _host,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the order is policy -> index -> intent -> wire -> tag', () {
    test('an unresolved policy never reaches the wire', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(policy: null, store: store);
      int calls = 0;
      await expectLater(
        _creator(container, policy: null).create((_) async {
          calls++;
          return 's-1';
        }),
        throwsA(isA<DshScopeDenied>()),
      );
      expect(calls, 0);
    });

    test('an untrusted index never reaches the wire', () async {
      final _ScopeStore store = _ScopeStore('{broken');
      final ProviderContainer container = _container(store: store);
      int calls = 0;
      await expectLater(
        _creator(container, policy: 'cooperative').create((_) async {
          calls++;
          return 's-1';
        }),
        throwsA(isA<DshScopeDenied>()),
      );
      expect(calls, 0, reason: 'a rewritten id could not be recorded afterwards');
    });

    test('an intent that cannot be written never reaches the wire', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final _IntentStore intents = _IntentStore()..failWrites = true;
      int calls = 0;
      await expectLater(
        _creator(container, policy: 'cooperative', intents: intents).create((_) async {
          calls++;
          return 's-1';
        }),
        throwsA(isA<DshScopeDenied>()),
      );
      expect(calls, 0, reason: 'no creation without a durable record');
    });

    test('a durable intent is written before the wire and cleared after', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final _IntentStore intents = _IntentStore();
      String? intentDuringCall;
      final String id = await _creator(container, policy: 'cooperative', intents: intents).create((requested) async {
        intentDuringCall = intents.value;
        expect(requested, startsWith(DshScopedIds.cooperativePrefix));
        return requested!;
      });
      expect(id, startsWith(DshScopedIds.cooperativePrefix));
      expect(intentDuringCall, isNotNull, reason: 'recorded before the call');
      expect(intents.value, isNull, reason: 'cleared after the tag landed');
      expect(container.read(dshScopeIndexProvider).visibleTo('cooperative', _host, id), isTrue);
      expect(container.read(dshScopeIndexProvider).visibleTo('independent', _host, id), isTrue,
          reason: 'one space: a v29 cooperative id is not hidden from the other wire');
    });
  });

  group('the engine may rewrite the id', () {
    test('a rewritten id is tagged with the wire that asked for it', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final String id = await _creator(container, policy: 'cooperative').create((requested) async {
        expect(requested, startsWith(DshScopedIds.cooperativePrefix));
        return 'engine-rewritten-7';
      });
      expect(id, 'engine-rewritten-7');
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.tagFor(_host, 'engine-rewritten-7'), 'cooperative');
      expect(index.ownerOf(_host, 'engine-rewritten-7').source, DshOwnerSource.indexed,
          reason: 'the rewrite is recorded, not guessed');
      expect(index.visibleTo('cooperative', _host, 'engine-rewritten-7'), isTrue);
      expect(index.visibleTo('independent', _host, 'engine-rewritten-7'), isTrue,
          reason: 'one space: the tag is a marker, not a wall');
    });

    test('an empty id from the engine is refused, not adopted', () async {
      final ProviderContainer container = _container(store: _ScopeStore());
      await expectLater(
        _creator(container, policy: 'cooperative').create((_) async => ''),
        throwsA(isA<DshScopeDenied>()),
      );
      expect(container.read(dshScopeIndexProvider).tags, isEmpty);
    });
  });

  group('failures after the wire', () {
    test('a call that throws keeps the intent and is not retried', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final _IntentStore intents = _IntentStore();
      int calls = 0;
      await expectLater(
        _creator(container, policy: 'cooperative', intents: intents).create((_) async {
          calls++;
          throw StateError('transport died');
        }),
        throwsA(isA<DshScopeDenied>()),
      );
      expect(calls, 1, reason: 'no destructive retry');
      expect(intents.value, isNotNull, reason: 'the outcome is unknown, so the intent stays');
      expect(dshOpenIntents(intents), completion(hasLength(1)));
    });

    test('a tag that cannot be written leaves the id pending, never independent', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final _IntentStore intents = _IntentStore();
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      store.failWrites = true;
      await expectLater(
        _creator(container, policy: 'cooperative', intents: intents).create((_) async => 'engine-id'),
        throwsA(isA<DshScopeDenied>()),
      );
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.isPending(_host, 'engine-id'), isTrue);
      expect(index.visibleTo('independent', _host, 'engine-id'), isFalse);
      expect(index.visibleTo('cooperative', _host, 'engine-id'), isFalse);
      expect(intents.value, isNotNull, reason: 'kept so a restart can hide it too');
    });

    test('a cancelled creation still checks the caller intent before the wire', () async {
      final ProviderContainer container = _container(store: _ScopeStore());
      int calls = 0;
      await expectLater(
        _creator(container, policy: 'cooperative').create((_) async {
          calls++;
          return 's-1';
        }, checkCurrent: () => throw StateError('superseded')),
        throwsA(isA<StateError>()),
      );
      expect(calls, 0);
    });
  });

  group('recovery after a crash', () {
    test('an unconfirmed intent hides the sessions it may have created', () async {
      final _ScopeStore store = _ScopeStore();
      final _IntentStore intents = _IntentStore();
      final ProviderContainer container = _container(store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();

      final DateTime now = DateTime.now();
      // A creation that started and never reported back.
      final DshCreationIntent intent = DshCreationIntent(
        operationId: 'op-1',
        hostKey: _host,
        policyWire: 'cooperative',
        requestedId: 'coop-1-1',
        createdAtMs: now.millisecondsSinceEpoch,
      );
      await intents.write(DshCreationIntent.encodeAll(<DshCreationIntent>[intent]));

      final DshScopeRecovery recovery = DshScopeRecovery(
        index: container.read(dshScopeIndexProvider.notifier),
        intents: intents,
        hostKey: _host,
      );
      final List<String> suspects = recovery.suspects(intent, <({String sessionId, DateTime updatedAt})>[
        (sessionId: 'engine-rewritten-7', updatedAt: now),
        (sessionId: 'old-session', updatedAt: now.subtract(const Duration(days: 3))),
        (sessionId: 'coop-9-9', updatedAt: now),
      ]);
      expect(suspects, <String>['engine-rewritten-7'],
          reason: 'only untagged sessions created around the intent');

      expect(await recovery.hideSuspects(<({String sessionId, DateTime updatedAt})>[
        (sessionId: 'engine-rewritten-7', updatedAt: now),
      ]), 1);
      final DshScopeIndex hidden = container.read(dshScopeIndexProvider);
      expect(hidden.visibleTo('independent', _host, 'engine-rewritten-7'), isFalse,
          reason: 'an unrecorded cooperative creation must not surface as independent');
      expect(hidden.visibleTo('cooperative', _host, 'engine-rewritten-7'), isFalse,
          reason: 'and it is not claimed either, until a person says so');

      // The person says: it is mine, cooperative.
      await recovery.adopt(intent, <String>['engine-rewritten-7'], 'cooperative');
      final DshScopeIndex adopted = container.read(dshScopeIndexProvider);
      expect(adopted.tagFor(_host, 'engine-rewritten-7'), 'cooperative');
      expect(adopted.isPending(_host, 'engine-rewritten-7'), isFalse);
      expect(adopted.visibleTo('cooperative', _host, 'engine-rewritten-7'), isTrue);
      expect(adopted.visibleTo('independent', _host, 'engine-rewritten-7'), isTrue,
          reason: 'one space: the recovery records the marker, it does not fence it off');
      expect(await dshOpenIntents(intents), isEmpty, reason: 'the intent is closed');
    });

    test('a stale intent is dropped, so it cannot hide new conversations', () async {
      final _IntentStore intents = _IntentStore();
      final DshCreationIntent stale = DshCreationIntent(
        operationId: 'op-old',
        hostKey: _host,
        policyWire: 'cooperative',
        requestedId: null,
        createdAtMs: DateTime.now()
            .subtract(DshCreationIntent.ttl + const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );
      await intents.write(DshCreationIntent.encodeAll(<DshCreationIntent>[stale]));
      expect(await dshOpenIntents(intents), isEmpty);
    });

    test('a read failure can be retried explicitly without losing the value', () async {
      final _ScopeStore store = _ScopeStore();
      final ProviderContainer container = _container(store: store);
      final DshScopeIndexController controller = container.read(dshScopeIndexProvider.notifier);
      await controller.ensureReady();
      expect(await controller.tag(_host, 's-1', 'cooperative'), isTrue);
      final String? before = store.value;

      // The store answers nothing for a while.
      store.value = null;
      expect(await controller.reload(), isTrue, reason: 'empty is a valid, trusted index');
      store.value = before;
      expect(await controller.reload(), isTrue);
      expect(container.read(dshScopeIndexProvider).tagFor(_host, 's-1'), 'cooperative',
          reason: 'the retry reads the value back, it does not overwrite it');
    });
  });
}
