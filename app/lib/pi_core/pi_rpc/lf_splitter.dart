/// Strict JSONL framing for the Pi RPC stream.
///
/// Pi's docs are explicit: records are separated by LF (`\n`) only, and an
/// optional preceding CR is stripped. Generic line readers (Dart's
/// `LineSplitter`, Node's `readline`) also break on `\r`, `U+2028` and
/// `U+2029`, which are legal inside JSON strings, so they are not used here.
library;

class LfLineSplitter {
  final StringBuffer _buffer = StringBuffer();

  /// Feeds one decoded chunk and returns the records it completed.
  ///
  /// A trailing `\r` is removed from each record. Empty records are dropped.
  List<String> add(String chunk) {
    if (chunk.isEmpty) return const <String>[];
    _buffer.write(chunk);
    final String buffered = _buffer.toString();
    if (!buffered.contains('\n')) return const <String>[];

    final List<String> parts = buffered.split('\n');
    final String remainder = parts.removeLast();
    _buffer
      ..clear()
      ..write(remainder);

    final List<String> records = <String>[];
    for (final String part in parts) {
      final String record = _stripCr(part);
      if (record.trim().isNotEmpty) records.add(record);
    }
    return records;
  }

  /// The unfinished tail, if any. Only meaningful after the stream ends.
  String get pending => _buffer.toString();

  /// Flushes a final record that arrived without a terminating LF.
  List<String> flush() {
    final String rest = _stripCr(_buffer.toString());
    _buffer.clear();
    if (rest.trim().isEmpty) return const <String>[];
    return <String>[rest];
  }

  static String _stripCr(String value) =>
      value.endsWith('\r') ? value.substring(0, value.length - 1) : value;
}
