// SPDX-License-Identifier: AGPL-3.0
// DSH sessions under the engine policy: the pure rules a live engine cannot be
// asked to prove.
//
//   * the independent scope keeps the key this app has always used, so a device
//     that never switches policy never migrates;
//   * the cooperative scope has its own key, so its chat cannot reopen — or
//     write into — the independent conversation;
//   * an unknown policy has no key and no dispatch: nothing is created, nothing
//     is restored, and the reason says so.
//
// Run inside the app tree: `flutter test test/state/dsh_session_scope_test.dart`
library;

import 'package:dsh_app/state/dsh_session_scope.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the scope', () {
    test('independent is the key already on the device', () {
      final DshSessionScope scope = DshSessionScope.resolve(policyWire: 'independent');
      expect(scope.policy, DshPolicy.independent);
      expect(scope.selectionKey, 'last_session_selection');
      expect(scope.selectionKey, DshSessionScope.legacySelectionKey);
      expect(scope.dispatchAllowed, isTrue);
      expect(scope.acceptsUnboundLegacy(), isTrue);
    });

    test('cooperative has its own key and never adopts the legacy id', () {
      final DshSessionScope scope = DshSessionScope.resolve(policyWire: 'cooperative');
      expect(scope.policy, DshPolicy.cooperative);
      expect(scope.selectionKey, isNot(DshSessionScope.legacySelectionKey));
      expect(scope.selectionKey, 'last_session_selection:cooperative');
      expect(scope.dispatchAllowed, isTrue);
      expect(scope.acceptsUnboundLegacy(), isFalse);
    });

    test('unknown and unrecognised policies have no key and no dispatch', () {
      for (final String? wire in <String?>[null, '', '  ', 'coop', 'cooperative-ish', 'both']) {
        final DshSessionScope scope = DshSessionScope.resolve(policyWire: wire);
        expect(scope.policy, isNull, reason: 'wire: $wire');
        expect(scope.selectionKey, isNull, reason: 'wire: $wire');
        expect(scope.dispatchAllowed, isFalse, reason: 'wire: $wire');
        expect(scope.reason, isNotNull);
        expect(scope.acceptsUnboundLegacy(), isFalse);
      }
    });

    test('case and whitespace are not an unknown policy', () {
      expect(DshSessionScope.resolve(policyWire: ' Independent ').policy, DshPolicy.independent);
      expect(DshSessionScope.resolve(policyWire: 'COOPERATIVE').policy, DshPolicy.cooperative);
    });
  });

  group('a stored selection', () {
    const String host = 'local:phone';

    test('round-trips for its own host', () {
      final DshSessionScope scope = DshSessionScope.resolve(policyWire: 'cooperative');
      final Object? raw = scope.encode(hostKey: host, sessionId: 's-42');
      expect(scope.decode(raw: raw, hostKey: host), 's-42');
      expect(scope.decodeState(raw: raw, hostKey: host), (stored: true, sessionId: 's-42'));
    });

    test('an explicit new chat stays distinguishable from nothing stored', () {
      final DshSessionScope scope = DshSessionScope.legacy;
      final Object? raw = scope.encode(hostKey: host, sessionId: null);
      expect(scope.decodeState(raw: raw, hostKey: host), (stored: true, sessionId: null));
      expect(scope.decodeState(raw: null, hostKey: host), (stored: false, sessionId: null));
    });

    test('another host is not this host', () {
      final DshSessionScope scope = DshSessionScope.legacy;
      final Object? raw = scope.encode(hostKey: 'remote:box', sessionId: 's-1');
      expect(scope.decode(raw: raw, hostKey: host), isNull);
      expect(scope.decodeState(raw: raw, hostKey: host).stored, isFalse);
    });

    test('a corrupt value reads as nothing stored', () {
      final DshSessionScope scope = DshSessionScope.legacy;
      expect(scope.decodeState(raw: 'not a map', hostKey: host).stored, isFalse);
      expect(scope.decodeState(raw: <String, Object?>{'host': host, 'sessionId': 7}, hostKey: host).stored, isFalse);
    });

    test('an unknown policy restores nothing at all', () {
      final DshSessionScope unknown = DshSessionScope.resolve(policyWire: null);
      final Object? raw = DshSessionScope.legacy.encode(hostKey: host, sessionId: 's-9');
      expect(unknown.decodeState(raw: raw, hostKey: host).stored, isFalse);
      expect(unknown.decode(raw: raw, hostKey: host), isNull);
    });
  });

  group('isolation between scopes', () {
    test('the same host and session id are two different keys', () {
      final DshSessionScope independent = DshSessionScope.resolve(policyWire: 'independent');
      final DshSessionScope cooperative = DshSessionScope.resolve(policyWire: 'cooperative');
      expect(independent.selectionKey, isNot(cooperative.selectionKey));
      // Both can hold a value; reading one scope's value never answers for the
      // other, because the keys differ (a map stands in for preferences here).
      final Map<String, Object?> prefs = <String, Object?>{
        independent.selectionKey!: independent.encode(hostKey: 'local:phone', sessionId: 's-indep'),
        cooperative.selectionKey!: cooperative.encode(hostKey: 'local:phone', sessionId: 's-coop'),
      };
      expect(independent.decode(raw: prefs[independent.selectionKey], hostKey: 'local:phone'), 's-indep');
      expect(cooperative.decode(raw: prefs[cooperative.selectionKey], hostKey: 'local:phone'), 's-coop');
      // A value that came from the other scope's key is refused even when its
      // host matches: the key is part of the contract.
      expect(
        cooperative.decode(raw: prefs[independent.selectionKey], hostKey: 'local:phone',
            fromKey: independent.selectionKey),
        isNull,
      );
    });

    test('the report names the key and the block reason', () {
      expect(DshSessionScope.resolve(policyWire: 'independent').report()['selectionKey'],
          DshSessionScope.legacySelectionKey);
      final Map<String, Object?> blocked = DshSessionScope.resolve(policyWire: null).report();
      expect(blocked['selectionKey'], isNull);
      expect(blocked['dispatchAllowed'], isFalse);
      expect(blocked['reason'], isNotNull);
    });
  });
}
