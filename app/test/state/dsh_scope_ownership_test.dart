// SPDX-License-Identifier: AGPL-3.0
// DSH scope ownership: what may be listed, selected and prompted — and what an
// ownership this app cannot establish must never become.
//
// v30 has one space, so the v29 `cooperative` tag no longer hides anything: a
// conversation created under that policy is listed, selectable and promptable
// exactly like an independent one. What the tag still carries is history, and
// what still holds is the fail-closed half.
//
// The regressions this file exists for:
//   * a `coop-` id or a `cooperative` tag from v29 stays reachable after the
//     policy was retired — no conversation silently disappears;
//   * more than 400 conversations: nothing is evicted, so no tag is lost;
//   * a corrupt or unreadable index: nothing is exposed, and the value on disk
//     is not overwritten;
//   * an unresolved readback while a creation is awaited: the conversation is
//     tagged but not opened;
//   * a tag that could not be written: the session is pending (hidden) until it
//     is explicitly recovered.
//
// Run inside the app tree: `flutter test test/state/dsh_scope_ownership_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/state/dsh_scope_ownership.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _host = 'local:phone';
const String _otherHost = 'remote:box';

DshScopeGate _gate(String? policy, DshScopeIndex index, {String host = _host}) =>
    DshScopeGate(policyWire: policy, index: index, hostKey: host);

DshScopeIndex _tagged(Map<String, String> tags, {String host = _host}) => DshScopeIndex(
      tags: <String, String>{
        for (final MapEntry<String, String> e in tags.entries) DshScopeIndex.keyOf(host, e.key): e.value,
      },
    );

/// A store that can be made to fail, and that keeps what it accepted.
class _Store implements DshScopeStore {
  _Store([this.value]);
  String? value;
  bool failWrites = false;
  bool failReads = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failReads) throw StateError('store unavailable');
    return value;
  }

  @override
  Future<bool> write(String raw) async {
    writes++;
    if (failWrites) return false;
    value = raw;
    return true;
  }
}

ProviderContainer _container({
  String? policy = 'independent',
  DshScopeStore? store,
}) {
  final ProviderContainer container = ProviderContainer(overrides: [
    dshPolicyWireProvider.overrideWithValue(policy),
    if (store != null) dshScopeStoreProvider.overrideWithValue(store),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the id carries the owner (durable, engine-native)', () {
    test('a cooperative id is cooperative even with an empty index', () {
      final DshScopeIndex index = DshScopeIndex();
      final DshOwner owner = index.ownerOf(_host, 'coop-1759000000000-7');
      expect(owner.policy, 'cooperative');
      expect(owner.source, DshOwnerSource.id);
    });

    test('a v29 cooperative id stays reachable in the one space', () {
      // v29 created these under the cooperative policy. v30 has one space, so
      // the prefix is history: the conversation is listed, selectable and
      // promptable like any other, instead of disappearing from the drawer.
      final DshScopeIndex index = DshScopeIndex();
      for (final String wire in <String>['independent', 'cooperative']) {
        expect(index.visibleTo(wire, _host, 'coop-1-1'), isTrue, reason: wire);
        expect(_gate(wire, index).visible('coop-1-1'), isTrue, reason: wire);
        _gate(wire, index).requirePrompt('coop-1-1');
      }
    });

    test('an engine-minted id is owned by the index instead', () {
      final DshScopeIndex index = _tagged(<String, String>{'s-9': 'cooperative'});
      expect(index.ownerOf(_host, 's-9').source, DshOwnerSource.indexed);
      expect(index.ownerOf(_host, 's-9').policy, 'cooperative');
      expect(index.visibleTo('cooperative', _host, 's-9'), isTrue);
      // One space: the tag is a marker, not a wall.
      expect(index.visibleTo('independent', _host, 's-9'), isTrue);
      _gate('independent', index).requirePrompt('s-9');
    });

    test('an id and a tag that disagree are a conflict, never a guess', () {
      final DshScopeIndex index = _tagged(<String, String>{'coop-1-1': 'independent'});
      expect(index.ownerOf(_host, 'coop-1-1').source, DshOwnerSource.conflict);
      expect(index.visibleTo('independent', _host, 'coop-1-1'), isFalse);
      expect(index.visibleTo('cooperative', _host, 'coop-1-1'), isFalse);
      expect(() => _gate('independent', index).requirePrompt('coop-1-1'),
          throwsA(isA<DshScopeDenied>()));
    });

    test('minting only marks the cooperative space', () {
      expect(DshScopedIds.mint('cooperative'), startsWith(DshScopedIds.cooperativePrefix));
      expect(DshScopedIds.mint('independent'), isNull, reason: 'independent keeps engine ids');
      expect(DshScopedIds.mint(null), isNull);
    });
  });

  group('unbound is independent', () {
    test('a conversation from before this existed stays independent', () {
      final DshScopeIndex index = DshScopeIndex();
      expect(index.ownerOf(_host, 's-legacy').source, DshOwnerSource.unbound);
      expect(index.ownerOf(_host, 's-legacy').policy, 'independent');
      expect(index.visibleTo('independent', _host, 's-legacy'), isTrue);
      expect(index.visibleTo('cooperative', _host, 's-legacy'), isTrue,
          reason: 'one space: either wire sees the same conversations');
    });
  });

  group('fail-closed', () {
    test('an unloaded index exposes nothing, not even unbound sessions', () {
      final DshScopeIndex index = DshScopeIndex.unloaded;
      expect(index.visibleTo('independent', _host, 's-legacy'), isFalse);
      expect(index.visibleTo('cooperative', _host, 's-legacy'), isFalse);
      expect(() => _gate('independent', index).requirePrompt('s-legacy'),
          throwsA(isA<DshScopeDenied>()));
    });

    test('a corrupt value is untrusted: nothing is exposed, nothing is guessed', () {
      for (final String raw in <String>[
        'not json',
        '{"v":1,"tags":{}}',
        '{"v":2,"tags":"nope"}',
        '{"v":2,"tags":{"local:phone/s-1":"both"}}',
        '{"v":2,"tags":{},"pending":7}',
      ]) {
        final ({DshScopeIndex index, bool ok}) read = DshScopeIndex.decode(raw);
        expect(read.ok, isFalse, reason: raw);
        expect(read.index.trusted, isFalse, reason: raw);
        // The dangerous direction is closed: an id the index would have had to
        // explain is not exposed as independent.
        expect(read.index.visibleTo('independent', _host, 's-legacy'), isFalse, reason: raw);
        expect(read.index.visibleTo('independent', _host, 's-1'), isFalse, reason: raw);
        // Fail-closed reaches the id carrier too: an id that carries its own
        // owner (`coop-…`) is still hidden while the index is untrusted, because
        // "may this be listed and prompted" is answered for the local list and an
        // unreadable index is "unknown", not "no tags". Both wires agree now that
        // there is one space.
        expect(read.index.visibleTo('cooperative', _host, 'coop-1-1'), isFalse, reason: raw);
        expect(read.index.visibleTo('independent', _host, 'coop-1-1'), isFalse, reason: raw);
        expect(() => _gate('independent', read.index).requirePrompt('coop-1-1'),
            throwsA(isA<DshScopeDenied>()), reason: raw);
        expect(read.index.error, isNotNull, reason: raw);
      }
    });

    test('an unknown policy refuses every prompt and every session', () {
      final DshScopeIndex index = _tagged(<String, String>{'s-1': 'cooperative'});
      for (final String id in <String>['s-1', 's-legacy', 'coop-1-1']) {
        expect(index.visibleTo(null, _host, id), isFalse, reason: id);
        expect(() => _gate(null, index).requirePrompt(id), throwsA(isA<DshScopeDenied>()));
      }
      expect(_gate(null, index).mayCreate, isFalse);
    });

    test('a corrupt stored value leaves the index untrusted', () async {
      final _Store store = _Store('{broken');
      final ProviderContainer container = _container(store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.ready, isTrue);
      expect(index.trusted, isFalse, reason: 'unreadable JSON is not "no tags"');
      expect(index.visibleTo('independent', _host, 's-legacy'), isFalse);
    });

    test('a corrupt value is never overwritten by a write', () async {
      final _Store store = _Store('{broken');
      final ProviderContainer container = _container(store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final bool written =
          await container.read(dshScopeIndexProvider.notifier).tag(_host, 's-new', 'cooperative');
      expect(written, isFalse);
      expect(store.value, '{broken', reason: 'the only record of other conversations is kept');
      expect(store.writes, 0);
    });

    test('an unreadable store leaves the index unready', () async {
      final _Store store = _Store()..failReads = true;
      final ProviderContainer container = _container(store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.ready, isFalse);
      expect(index.visibleTo('independent', _host, 's-legacy'), isFalse);
    });
  });

  group('no eviction', () {
    test('500 cooperative conversations all stay cooperative', () {
      DshScopeIndex index = DshScopeIndex();
      for (int i = 0; i < 500; i++) {
        index = index.withTag(_host, 's-$i', 'cooperative');
      }
      expect(index.tags.length, 500);
      for (final String id in <String>['s-0', 's-250', 's-499']) {
        expect(index.visibleTo('cooperative', _host, id), isTrue, reason: id);
        expect(index.visibleTo('independent', _host, id), isTrue,
            reason: 'still tagged cooperative, and still reachable: $id');
        expect(index.tagFor(_host, id), 'cooperative', reason: 'no rewrite: $id');
      }
      final ({DshScopeIndex index, bool ok}) read = DshScopeIndex.decode(index.encode());
      expect(read.ok, isTrue);
      expect(read.index.tags.length, 500, reason: 'round-trip keeps every tag');
    });

    test('500 tags survive the real store, and none becomes independent', () async {
      final _Store store = _Store();
      final ProviderContainer container = _container(policy: 'cooperative', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndexController controller = container.read(dshScopeIndexProvider.notifier);
      for (int i = 0; i < 500; i++) {
        await controller.tag(_host, 's-$i', 'cooperative');
      }
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.tags.length, 500);
      expect(index.visibleTo('independent', _host, 's-0'), isTrue,
          reason: 'the tag is history, not a wall');
      expect(index.tagFor(_host, 's-0'), 'cooperative');
      final ({DshScopeIndex index, bool ok}) read = DshScopeIndex.decode(store.value);
      expect(read.ok, isTrue);
      expect(read.index.tags.length, 500);
    });
  });

  group('host scoping', () {
    test('the same session id on two hosts does not collide', () {
      final DshScopeIndex index = DshScopeIndex()
          .withTag(_host, 's-1', 'independent')
          .withTag(_otherHost, 's-1', 'cooperative');
      // Each host keeps its own tag (the key is host-scoped) ...
      expect(index.tagFor(_host, 's-1'), 'independent');
      expect(index.tagFor(_otherHost, 's-1'), 'cooperative');
      // ... and both are reachable in the one space, on their own host.
      for (final String wire in <String>['independent', 'cooperative']) {
        expect(index.visibleTo(wire, _host, 's-1'), isTrue, reason: wire);
        expect(index.visibleTo(wire, _otherHost, 's-1'), isTrue, reason: wire);
      }
      // A host with no record at all: the id is unbound, and unbound is the one
      // space — visible. Fail-closed covers an unresolved readback, an untrusted
      // index, a pending tag and a conflicting one, not "this host said nothing".
      expect(index.visibleTo('independent', 'remote:other', 's-1'), isTrue);
      expect(index.ownerOf('remote:other', 's-1').source, DshOwnerSource.unbound);
    });
  });

  group('writes', () {
    test('concurrent tags are serialized and none is lost', () async {
      final _Store store = _Store();
      final ProviderContainer container = _container(policy: 'cooperative', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndexController controller = container.read(dshScopeIndexProvider.notifier);
      await Future.wait(<Future<bool>>[
        for (int i = 0; i < 20; i++) controller.tag(_host, 's-$i', 'cooperative'),
      ]);
      expect(container.read(dshScopeIndexProvider).tags.length, 20);
      final ({DshScopeIndex index, bool ok}) read = DshScopeIndex.decode(store.value);
      expect(read.ok, isTrue);
      expect(read.index.tags.length, 20, reason: 'what landed on disk matches memory');
    });

    test('a failed write leaves the session pending and hidden, recoverable explicitly', () async {
      final _Store store = _Store()..failWrites = true;
      final ProviderContainer container = _container(policy: 'cooperative', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndexController controller = container.read(dshScopeIndexProvider.notifier);

      final bool ok = await controller.tag(_host, 's-pending', 'cooperative');
      expect(ok, isFalse);
      controller.markPending(_host, 's-pending');
      DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.isPending(_host, 's-pending'), isTrue);
      expect(index.visibleTo('cooperative', _host, 's-pending'), isFalse, reason: 'hidden');
      expect(index.visibleTo('independent', _host, 's-pending'), isFalse,
          reason: 'and not exposed as independent either');

      // The store recovers; the person's explicit adoption makes it durable.
      store.failWrites = false;
      expect(await controller.adopt(_host, 's-pending', 'cooperative'), isTrue);
      index = container.read(dshScopeIndexProvider);
      expect(index.isPending(_host, 's-pending'), isFalse);
      expect(index.visibleTo('cooperative', _host, 's-pending'), isTrue);
    });

    test('an id that carries its owner needs no local tag', () async {
      final _Store store = _Store();
      final ProviderContainer container = _container(policy: 'cooperative', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final DshScopeIndexController controller = container.read(dshScopeIndexProvider.notifier);
      expect(await controller.tag(_host, 'coop-1-1', 'cooperative'), isTrue);
      expect(await controller.tag(_host, 'coop-1-1', 'independent'), isFalse,
          reason: 'a tag may not contradict the id');
      expect(container.read(dshScopeIndexProvider).tags, isEmpty);
    });
  });

  group('a creation awaited across an unresolved readback', () {
    test('the conversation is tagged but not opened until the readback resolves', () async {
      final _Store store = _Store();
      final ProviderContainer container = _container(policy: 'independent', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();

      // What the creation path does: snapshot the readback, await the engine,
      // and register with the snapshot. Here the readback is gone when it
      // returns — the one thing that still refuses the open.
      final String? snapshot = container.read(dshPolicyWireProvider);
      final ProviderContainer unresolved = _container(policy: null, store: store);
      await unresolved.read(dshScopeIndexProvider.notifier).ensureReady();

      final bool owned = await dshRegisterCreatedSessionIn(
        sessionId: 's-created',
        policyWire: snapshot,
        currentPolicyWire: unresolved.read(dshPolicyWireProvider),
        hostKey: _host,
        controller: unresolved.read(dshScopeIndexProvider.notifier),
        index: () => unresolved.read(dshScopeIndexProvider),
      );

      expect(owned, isFalse, reason: 'nothing is opened while the readback is unknown');
      final DshScopeIndex index = unresolved.read(dshScopeIndexProvider);
      expect(index.tagFor(_host, 's-created'), 'independent', reason: 'tagged with the snapshot');
      // The tag is on disk, but an unresolved readback shows and sends nothing.
      expect(index.visibleTo(null, _host, 's-created'), isFalse);
      expect(_gate(null, index).visible('s-created'), isFalse);
      expect(() => _gate(null, index).requirePrompt('s-created'), throwsA(isA<DshScopeDenied>()));
      // Once the readback resolves, the same conversation is there — under
      // either wire, because there is one space.
      expect(index.visibleTo('independent', _host, 's-created'), isTrue);
      expect(_gate('cooperative', index).visible('s-created'), isTrue,
          reason: 'a resolved readback lists it, whichever wire it carries');
      _gate('cooperative', index).requirePrompt('s-created');
    });

    test('a registration whose write fails is pending, not independent', () async {
      final _Store store = _Store()..failWrites = true;
      final ProviderContainer container = _container(policy: 'cooperative', store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final bool owned = await dshRegisterCreatedSessionIn(
        sessionId: 's-created',
        policyWire: 'cooperative',
        currentPolicyWire: 'cooperative',
        hostKey: _host,
        controller: container.read(dshScopeIndexProvider.notifier),
        index: () => container.read(dshScopeIndexProvider),
      );
      expect(owned, isFalse);
      final DshScopeIndex index = container.read(dshScopeIndexProvider);
      expect(index.isPending(_host, 's-created'), isTrue);
      expect(index.visibleTo('independent', _host, 's-created'), isFalse,
          reason: 'a failed tag must never look like an independent conversation');
    });

    test('an unknown snapshot creates nothing that can be opened', () async {
      final _Store store = _Store();
      final ProviderContainer container = _container(policy: null, store: store);
      await container.read(dshScopeIndexProvider.notifier).ensureReady();
      final bool owned = await dshRegisterCreatedSessionIn(
        sessionId: 's-x',
        policyWire: null,
        currentPolicyWire: null,
        hostKey: _host,
        controller: container.read(dshScopeIndexProvider.notifier),
        index: () => container.read(dshScopeIndexProvider),
      );
      expect(owned, isFalse);
      expect(container.read(dshScopeIndexProvider).tags, isEmpty);
    });
  });
}
