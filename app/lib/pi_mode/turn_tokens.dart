// SPDX-License-Identifier: AGPL-3.0
// Normal-turn tokens: one open turn per send, closed only by settlement — never
// by the prompt acknowledgement.
//
// The audit's finding: `client.prompt` returning means the prompt was *admitted*,
// not that the turn is over. Closing there ends a turn whose answer is still
// streaming (and, with delegation, cancels a child mid-work). So the close is
// driven by settlement, cancellation, dispose or a rejected delivery, and the
// pairing is explicit:
//
//   * every start records its token; every end consumes exactly one;
//   * a token that is no longer the newest is *stale*: its end is ignored, so a
//     late settlement from a superseded send cannot close the live turn;
//   * a rejection (the wire refused) closes at once — nothing is streaming;
//   * dispose closes whatever is open, so nothing is left dangling.
library;

/// What closes a turn, for the log and for tests.
enum TurnClose {
  settled,
  cancelled,
  rejected,
  disposed,
}

/// The token bookkeeping for one engine's normal turns.
class TurnTokens {
  TurnTokens({required this.prefix});

  final String prefix;
  int _seq = 0;
  /// Tokens opened and not yet closed, in open order. A superseded turn stays
  /// here until its own end arrives: every start must pair with exactly one end,
  /// and a late end may only ever close its own token.
  final List<String> _openTokens = <String>[];
  String? _open;

  /// The turn currently open, if any.
  String? get open => _open;

  /// Every (token, close) pair, in order — what a test asserts on.
  final List<({String token, TurnClose how})> closed = <({String token, TurnClose how})>[];

  /// Opens a turn and answers its unique token.
  String openTurn() {
    final String token = '$prefix${++_seq}';
    _openTokens.add(token);
    _open = token;
    return token;
  }

  /// Closes [token] when it is still the open one. Returns the close reason when
  /// it closed something, null when the token was stale or already closed.
  TurnClose? close(String token, TurnClose how) {
    if (!_openTokens.remove(token)) return null;
    if (_open == token) _open = _openTokens.isEmpty ? null : _openTokens.last;
    closed.add((token: token, how: how));
    return how;
  }

  /// Closes whatever is still open, newest first.
  TurnClose? closeOpen(TurnClose how) {
    if (_openTokens.isEmpty) return null;
    return close(_openTokens.last, how);
  }

  /// How many turns are still open — a leak shows up here.
  int get openCount => _openTokens.length;

  /// True when [token] is the turn that may still be extended.
  bool isOpen(String token) => _open == token;
}
