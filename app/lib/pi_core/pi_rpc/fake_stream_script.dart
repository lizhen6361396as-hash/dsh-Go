/// Parses the deterministic fake-stream fixture (`assets/fixtures/fake_stream.jsonl`).
///
/// The fixture is the same record shape Pi emits, so the fake server, the
/// reducer and the real client all consume identical bytes. It is a fixture,
/// not a capture: it is written against `docs/json.md`, because this device has
/// no model configured (see `docs/verification.md`).
library;

import 'dart:convert';

class FakeStreamScript {
  FakeStreamScript(this.records);

  final List<Map<String, dynamic>> records;

  static FakeStreamScript parse(String jsonl) {
    final List<Map<String, dynamic>> records = <Map<String, dynamic>>[];
    final List<String> lines = jsonl.split('\n');
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i].trimRight();
      if (line.isEmpty || line.startsWith('#')) continue;
      final Object? decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) {
        throw FormatException('fixture line ${i + 1} is not a JSON object');
      }
      records.add(decoded);
    }
    return FakeStreamScript(records);
  }
}
