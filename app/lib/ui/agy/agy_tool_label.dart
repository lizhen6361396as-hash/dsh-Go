// What one agy tool row says: a short, localized verb plus the agent's own
// detail, never an invented one.
//
// agy speaks ACP. A `tool_call` carries a free-text `title` the agent wrote
// (English, e.g. `File ../opt/app/package.json`) and a closed `kind`
// (`read` / `edit` / `search` / `execute` / …). Only the kind is a vocabulary we
// can translate, so:
//
//   * the verb comes from the kind when the protocol sent one;
//   * with no kind, a *recognizable* leading tool word (`Update file`, `Run
//     command`, `view_file`, …) supplies the kind — the names below are the ones
//     the installed agy binary advertises, read from the binary itself, not
//     guessed from a prompt;
//   * the title minus that leading tool word is the row's real detail (path,
//     command, query) and is shown as the agent wrote it;
//   * a title we cannot split stays whole as the detail, so nothing is lost and
//     nothing is invented: the verb falls back to 「调用工具」.
//
// Pure Dart (no widgets) so `dart test` can pin the mapping without a phone.
library;

import '../../l10n/l10n.dart';

/// The ACP `ToolKind` values this app has a word for.
enum AgyToolKind { read, edit, delete, move, search, execute, think, fetch, switchMode, other }

/// ACP's own enum, plus the two spellings agents use (`switch_mode` / `switchMode`).
AgyToolKind agyToolKindOf(String? raw) => switch (raw?.trim().toLowerCase()) {
  'read' || 'view' => AgyToolKind.read,
  'edit' || 'write' || 'create' => AgyToolKind.edit,
  'delete' || 'remove' => AgyToolKind.delete,
  'move' || 'rename' => AgyToolKind.move,
  'search' || 'grep' || 'find' => AgyToolKind.search,
  'execute' || 'run' || 'command' || 'terminal' || 'bash' => AgyToolKind.execute,
  'think' || 'thought' || 'reason' => AgyToolKind.think,
  'fetch' || 'web' || 'url' => AgyToolKind.fetch,
  'switch_mode' || 'switchmode' => AgyToolKind.switchMode,
  _ => AgyToolKind.other,
};

/// One rendered line: a localized verb and the agent's own detail.
class AgyToolLine {
  const AgyToolLine({required this.verb, required this.target, required this.glyph, required this.kind});

  /// Localized short verb (`读取`, `编辑`, `运行`, …).
  final String verb;

  /// The real detail the agent sent (path / command / query / whole title);
  /// null when the agent sent no title at all. Never synthesized.
  final String? target;

  /// A DSH tool name, so the row reuses the app's own glyph + tone for it.
  final String glyph;

  final AgyToolKind kind;
}

/// agy's own tool names (as `grep -a` finds them in the installed binary:
/// view_file, write_to_file, replace_file_content, run_command, grep_search,
/// list_directory, search_web, read_url, delete_file, …), mapped to the ACP
/// kind the same call would report.
const Map<String, AgyToolKind> _agyToolNames = <String, AgyToolKind>{
  'view_file': AgyToolKind.read,
  'view_file_outline': AgyToolKind.read,
  'list_directory': AgyToolKind.read,
  'list_dir': AgyToolKind.read,
  'read_file': AgyToolKind.read,
  'write_to_file': AgyToolKind.edit,
  'update_file': AgyToolKind.edit,
  'edit_file': AgyToolKind.edit,
  'replace_file_content': AgyToolKind.edit,
  'multi_replace_file_content': AgyToolKind.edit,
  'run_command': AgyToolKind.execute,
  'run_terminal_cmd': AgyToolKind.execute,
  'grep_search': AgyToolKind.search,
  'find_by_name': AgyToolKind.search,
  'search_web': AgyToolKind.fetch,
  'read_url': AgyToolKind.fetch,
  'delete_file': AgyToolKind.delete,
  'move_file': AgyToolKind.move,
};

/// Nouns an English title puts between its verb and its target
/// (`Update file ../x`, `Run command npm test`, `Read URL …`).
const Set<String> _labels = <String>{
  'file',
  'files',
  'command',
  'directory',
  'dir',
  'url',
  'page',
  'path',
  'the',
  'a',
  'an',
};

/// A leading English word the agent uses for an action, when it wrote no kind.
const Map<String, AgyToolKind> _prefixKinds = <String, AgyToolKind>{
  'read': AgyToolKind.read,
  'view': AgyToolKind.read,
  'show': AgyToolKind.read,
  'list': AgyToolKind.read,
  'open': AgyToolKind.read,
  'cat': AgyToolKind.read,
  'edit': AgyToolKind.edit,
  'update': AgyToolKind.edit,
  'write': AgyToolKind.edit,
  'create': AgyToolKind.edit,
  'replace': AgyToolKind.edit,
  'patch': AgyToolKind.edit,
  'apply': AgyToolKind.edit,
  'insert': AgyToolKind.edit,
  'delete': AgyToolKind.delete,
  'remove': AgyToolKind.delete,
  'move': AgyToolKind.move,
  'rename': AgyToolKind.move,
  'search': AgyToolKind.search,
  'grep': AgyToolKind.search,
  'find': AgyToolKind.search,
  'query': AgyToolKind.search,
  'run': AgyToolKind.execute,
  'exec': AgyToolKind.execute,
  'execute': AgyToolKind.execute,
  'command': AgyToolKind.execute,
  'bash': AgyToolKind.execute,
  'shell': AgyToolKind.execute,
  'fetch': AgyToolKind.fetch,
  'browse': AgyToolKind.fetch,
  'download': AgyToolKind.fetch,
  'think': AgyToolKind.think,
  'reason': AgyToolKind.think,
  'plan': AgyToolKind.think,
  'switch': AgyToolKind.switchMode,
};

/// Resolves the line for one tool call. `title` and `kind` are exactly what ACP
/// sent (`ToolChatItem.name` and `meta['agyKind']`); either may be null.
AgyToolLine agyToolLine({String? title, String? kind}) {
  final String raw = _oneLine(title ?? '');
  // `other` is ACP's own "unspecified": it must not override what the title says.
  final AgyToolKind? rawProtocol = kind == null || kind.trim().isEmpty ? null : agyToolKindOf(kind);
  final AgyToolKind? protocol = rawProtocol == AgyToolKind.other ? null : rawProtocol;

  AgyToolKind? inferred;
  String? target;

  if (raw.isNotEmpty) {
    final List<String> words = raw.split(' ');
    // 1. The title starts with one of agy's own tool names.
    final ({String prefix, String rest})? byName = _splitOffToolName(raw);
    if (byName != null) {
      inferred = _agyToolNames[byName.prefix];
      target = _tidy(byName.rest);
    } else {
      // 2. The title names its action in English: verb word first, then its target.
      int? verbAt;
      for (int i = 0; i < words.length && i <= 1; i++) {
        if (_prefixKinds[_word(words[i])] != null) {
          verbAt = i;
          break;
        }
      }
      if (verbAt != null) {
        inferred = _prefixKinds[_word(words[verbAt])];
        Iterable<String> rest = words.skip(verbAt + 1);
        while (rest.isNotEmpty && _labels.contains(_word(rest.first))) {
          rest = rest.skip(1);
        }
        if (rest.isNotEmpty) target = _tidy(rest.join(' '));
      } else {
        // 3. No verb word, but a bare label (`File ../x`) in front of a path.
        final int? at = _firstTargetWord(raw);
        if (at != null && at <= 2 && words.take(at).every(_isWord)) {
          target = _tidy(words.skip(at).join(' '));
        }
      }
    }
  }

  final AgyToolKind resolved = protocol ?? inferred ?? AgyToolKind.other;
  // Nothing separable: the whole title is the detail, as the agent wrote it.
  target ??= raw.isEmpty ? null : raw;
  // A title that is nothing but a verb or a placeholder (`tool`) is not a
  // detail: the row says the verb and stops there.
  final String? whole = target;
  if (whole != null) {
    final String single = _word(whole);
    if (single.isNotEmpty && single == whole.trim().toLowerCase() && _isBareLabel(single)) {
      target = null;
    }
  }

  return AgyToolLine(verb: _verb(resolved), target: target, glyph: _glyph(resolved), kind: resolved);
}

String _oneLine(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');

String _word(String value) => value.toLowerCase().replaceAll(RegExp(r'[^a-z_]'), '');

/// Words that are a *kind*, not a target: a title of just `tool` or `update`
/// must not be printed as if it were a path.
bool _isBareLabel(String word) => word == 'tool' || _prefixKinds.containsKey(word) || _labels.contains(word);

/// A plain English word (the tool's own label, e.g. `File`), not punctuation.
bool _isWord(String value) => RegExp(r'^[A-Za-z][A-Za-z_-]{0,15}$').hasMatch(value);

/// `view_file ../x/y.dart` → prefix `view_file`, rest `../x/y.dart`.
({String prefix, String rest})? _splitOffToolName(String raw) {
  final int space = raw.indexOf(' ');
  if (space <= 0) return null;
  final String prefix = _word(raw.substring(0, space));
  if (!_agyToolNames.containsKey(prefix)) return null;
  return (prefix: prefix, rest: raw.substring(space + 1));
}

/// Index of the first word that reads like a path / command target.
int? _firstTargetWord(String raw) {
  final List<String> words = raw.split(' ');
  for (int i = 0; i < words.length; i++) {
    final String word = words[i];
    if (word.startsWith('/') ||
        word.startsWith('./') ||
        word.startsWith('../') ||
        word.startsWith('~/') ||
        word.contains('/') ||
        word.contains('\\')) {
      return i == 0 ? null : i;
    }
  }
  return null;
}

/// Drops the separator an English title puts between its verb and its target.
String _tidy(String value) {
  final String out = value.trim().replaceFirst(RegExp(r'^[:：·\-–—]\s*'), '').trim();
  return out;
}

/// The three verbs no existing `appL10n` key names, kept here rather than in
/// `lib/l10n/parts` because that would mean regenerating `lib/l10n/gen` for an
/// additive integration (the same reason `AgyText` keeps its own copy).
String _own({required String en, required String zh}) => AppLocale.isEnglish ? en : zh;

String _verb(AgyToolKind kind) => switch (kind) {
  AgyToolKind.read => appL10n.botsGlyphRead,
  AgyToolKind.edit => appL10n.commonEdit,
  AgyToolKind.delete => appL10n.commonDelete,
  AgyToolKind.move => _own(en: 'Move', zh: '移动'),
  AgyToolKind.search => appL10n.botsGlyphSearch,
  AgyToolKind.execute => appL10n.botsGlyphRun,
  AgyToolKind.think => _own(en: 'Think', zh: '思考'),
  AgyToolKind.fetch => appL10n.botsGlyphOpenWeb,
  AgyToolKind.switchMode => _own(en: 'Switch mode', zh: '切换模式'),
  AgyToolKind.other => appL10n.activityToolCall,
};

/// A DSH tool name for the row's glyph. The app's own icon/tone table then
/// draws it, so agy rows look like the rest of the chat's tool rows.
String _glyph(AgyToolKind kind) => switch (kind) {
  AgyToolKind.read => 'read',
  AgyToolKind.edit || AgyToolKind.delete || AgyToolKind.move => 'edit',
  AgyToolKind.search => 'grep',
  AgyToolKind.execute => 'bash',
  AgyToolKind.think => 'todo_write',
  AgyToolKind.fetch => 'web_fetch',
  AgyToolKind.switchMode => 'skill',
  AgyToolKind.other => 'tool',
};
