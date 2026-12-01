// SPDX-License-Identifier: AGPL-3.0
// Turn tokens: opened per send, closed by settlement — never by the prompt's
// acknowledgement — and never by a stale token.
library;

import 'package:dsh_app/pi_mode/turn_tokens.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a unique token per send, and an acknowledgement closes nothing', () {
    final TurnTokens turns = TurnTokens(prefix: 'dsh:chat:');
    final String first = turns.openTurn();
    final String second = turns.openTurn();
    expect(first, isNot(second), reason: 'per send, not per conversation');
    expect(turns.open, second);
    // The first token's own settlement closes *it*, never the live turn.
    expect(turns.close(first, TurnClose.settled), TurnClose.settled);
    expect(turns.open, second, reason: 'the live turn is untouched');
    expect(turns.closed.single.token, first);
  });

  test('settlement closes the live turn exactly once', () {
    final TurnTokens turns = TurnTokens(prefix: 'pi:');
    final String token = turns.openTurn();
    expect(turns.close(token, TurnClose.settled), TurnClose.settled);
    expect(turns.close(token, TurnClose.settled), isNull, reason: 'paired once');
    expect(turns.closed.single.how, TurnClose.settled);
  });

  test('a rejected admission and a cancellation close their own turn', () {
    final TurnTokens turns = TurnTokens(prefix: 'dsh:chat:');
    final String rejected = turns.openTurn();
    expect(turns.close(rejected, TurnClose.rejected), TurnClose.rejected);

    final String cancelled = turns.openTurn();
    expect(turns.close(cancelled, TurnClose.cancelled), TurnClose.cancelled);
    expect(turns.closed.map((({String token, TurnClose how}) c) => c.how),
        <TurnClose>[TurnClose.rejected, TurnClose.cancelled]);
  });

  test('a rapid cancel/switch pairs every start with an end', () {
    final TurnTokens turns = TurnTokens(prefix: 'dsh:chat:');
    final List<String> started = <String>[turns.openTurn(), turns.openTurn(), turns.openTurn()];
    // The first two were superseded before they settled.
    turns.close(started[0], TurnClose.cancelled);
    turns.close(started[1], TurnClose.cancelled);
    expect(turns.open, started[2]);
    turns.close(started[2], TurnClose.settled);
    expect(turns.closed.length, 3, reason: 'every start has exactly one end');
    expect(turns.open, isNull);
    expect(turns.openCount, 0, reason: 'no leaked turn');
  });

  test('dispose closes whatever is open and nothing else', () {
    final TurnTokens turns = TurnTokens(prefix: 'pi:');
    expect(turns.closeOpen(TurnClose.disposed), isNull, reason: 'nothing open');
    turns.openTurn();
    expect(turns.closeOpen(TurnClose.disposed), TurnClose.disposed);
    expect(turns.open, isNull);
  });
}
