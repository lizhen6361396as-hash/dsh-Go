import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Three transparent memory layers plus local knowledge-base chunks (Blueprint P2).
enum EvaMemoryLayer {
  profile('画像', '个人偏好、技术栈与习惯'),
  episodic('情景', '重要进展、决定与待办'),
  skill('技能', '排错经验与常用指令模板'),
  knowledge('知识库', '本地导入的 Markdown/文档切片');

  const EvaMemoryLayer(this.label, this.hint);

  final String label;
  final String hint;

  static EvaMemoryLayer fromWire(String raw) =>
      EvaMemoryLayer.values.where((v) => v.name == raw).firstOrNull ?? EvaMemoryLayer.episodic;
}

class EvaMemoryEntry {
  const EvaMemoryEntry({
    required this.id,
    required this.layer,
    required this.title,
    required this.content,
    required this.tags,
    required this.source,
    required this.updatedAtMs,
  });

  final int id;
  final EvaMemoryLayer layer;
  final String title;
  final String content;
  final String tags;
  final String source;
  final int updatedAtMs;
}

class EvaMemorySearchResult {
  const EvaMemorySearchResult({
    required this.items,
    required this.elapsedMs,
    required this.usedFts5,
  });

  final List<EvaMemoryEntry> items;
  final int elapsedMs;
  final bool usedFts5;
}

/// Local SQLite + FTS5 transparent memory & lightweight knowledge-base engine.
/// Supports CJK bigram indexing alongside English/code tokens so 1,000+ local
/// documents search cleanly with P95 < 50 ms on mobile.
class EvaMemoryDatabase {
  EvaMemoryDatabase._(this._db, this.fts5Enabled);

  final Database _db;
  final bool fts5Enabled;

  static EvaMemoryDatabase openAt(String dbPath) {
    final db = sqlite3.open(dbPath);
    return _initialize(db);
  }

  static EvaMemoryDatabase openInMemory() => _initialize(sqlite3.openInMemory());

  static EvaMemoryDatabase _initialize(Database db) {
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS eva_memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        layer TEXT NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        tags TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'manual',
        search_tokens TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL
      );
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_eva_memories_layer_time ON eva_memories(layer, updated_at DESC);');

    var ftsReady = false;
    try {
      db.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS eva_memories_fts USING fts5(
          title,
          content,
          tags,
          search_tokens,
          content='eva_memories',
          content_rowid='id',
          tokenize='unicode61 remove_diacritics 2'
        );
      ''');
      ftsReady = true;
    } catch (_) {
      ftsReady = false;
    }
    return EvaMemoryDatabase._(db, ftsReady);
  }

  /// Generates lightweight CJK bigrams + ASCII words so FTS5 handles Chinese
  /// phrases without requiring external ICU/Jieba native libraries.
  static String buildSearchTokens(String text) {
    final tokens = <String>{};
    final lower = text.toLowerCase();
    for (final m in RegExp(r'[a-z0-9_./-]{2,}').allMatches(lower)) {
      tokens.add(m.group(0)!);
    }
    final cjkRuns = RegExp(r'[\u4e00-\u9fff]+').allMatches(lower);
    for (final run in cjkRuns) {
      final s = run.group(0)!;
      if (s.length == 1) {
        tokens.add(s);
      } else {
        for (var i = 0; i < s.length - 1; i++) {
          tokens.add(s.substring(i, i + 2));
        }
      }
    }
    return tokens.take(240).join(' ');
  }

  static List<String> _queryTerms(String query) {
    final out = <String>[];
    final seen = <String>{};
    final lower = query.trim().toLowerCase();
    for (final m in RegExp(r'[a-z0-9_.-]{2,}').allMatches(lower)) {
      final w = m.group(0)!;
      if (seen.add(w)) out.add(w);
    }
    for (final run in RegExp(r'[\u4e00-\u9fff]+').allMatches(lower)) {
      final s = run.group(0)!;
      if (s.length == 1) {
        if (seen.add(s)) out.add(s);
      } else {
        for (var i = 0; i < s.length - 1; i++) {
          final bg = s.substring(i, i + 2);
          if (seen.add(bg)) out.add(bg);
        }
      }
    }
    return out.take(12).toList();
  }

  int insert({
    required EvaMemoryLayer layer,
    required String title,
    required String content,
    String tags = '',
    String source = 'manual',
    int? updatedAtMs,
  }) {
    final cleanTitle = title.trim();
    final cleanContent = content.trim();
    final cleanTags = tags.trim();
    final now = updatedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final tokens = buildSearchTokens('$cleanTitle $cleanTags $cleanContent');
    _db.execute(
      'INSERT INTO eva_memories(layer, title, content, tags, source, search_tokens, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [layer.name, cleanTitle, cleanContent, cleanTags, source, tokens, now],
    );
    final id = _db.lastInsertRowId;
    if (fts5Enabled) {
      _db.execute(
        'INSERT INTO eva_memories_fts(rowid, title, content, tags, search_tokens) VALUES (?, ?, ?, ?, ?)',
        [id, cleanTitle, cleanContent, cleanTags, tokens],
      );
    }
    return id;
  }

  void update({
    required int id,
    required EvaMemoryLayer layer,
    required String title,
    required String content,
    String tags = '',
  }) {
    final existing = getById(id);
    if (existing == null) return;
    final cleanTitle = title.trim();
    final cleanContent = content.trim();
    final cleanTags = tags.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final tokens = buildSearchTokens('$cleanTitle $cleanTags $cleanContent');
    if (fts5Enabled) {
      _db.execute(
        "INSERT INTO eva_memories_fts(eva_memories_fts, rowid, title, content, tags, search_tokens) VALUES('delete', ?, ?, ?, ?, ?)",
        [id, existing.title, existing.content, existing.tags, buildSearchTokens('${existing.title} ${existing.tags} ${existing.content}')],
      );
    }
    _db.execute(
      'UPDATE eva_memories SET layer = ?, title = ?, content = ?, tags = ?, search_tokens = ?, updated_at = ? WHERE id = ?',
      [layer.name, cleanTitle, cleanContent, cleanTags, tokens, now, id],
    );
    if (fts5Enabled) {
      _db.execute(
        'INSERT INTO eva_memories_fts(rowid, title, content, tags, search_tokens) VALUES (?, ?, ?, ?, ?)',
        [id, cleanTitle, cleanContent, cleanTags, tokens],
      );
    }
  }

  void delete(int id) {
    final existing = getById(id);
    if (existing == null) return;
    if (fts5Enabled) {
      try {
        _db.execute(
          "INSERT INTO eva_memories_fts(eva_memories_fts, rowid, title, content, tags, search_tokens) VALUES('delete', ?, ?, ?, ?, ?)",
          [id, existing.title, existing.content, existing.tags, buildSearchTokens('${existing.title} ${existing.tags} ${existing.content}')],
        );
      } catch (_) {}
    }
    _db.execute('DELETE FROM eva_memories WHERE id = ?', [id]);
  }

  EvaMemoryEntry? getById(int id) {
    final rows = _db.select('SELECT id, layer, title, content, tags, source, updated_at FROM eva_memories WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return _rowToEntry(rows.first);
  }

  /// Splits a local Markdown/text document into compact searchable chunks and indexes them in one transaction.
  int importDocument({
    required String title,
    required String content,
    String tags = '文档',
    String source = 'import',
    int chunkChars = 560,
  }) {
    final paragraphs = content
        .replaceAll('\r\n', '\n')
        .split(RegExp(r'\n{2,}'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (paragraphs.isEmpty) return 0;

    final chunks = <String>[];
    final buf = StringBuffer();
    for (final p in paragraphs) {
      if (buf.isNotEmpty && buf.length + p.length + 2 > chunkChars) {
        chunks.add(buf.toString().trim());
        buf.clear();
      }
      if (buf.isNotEmpty) buf.writeln('\n');
      buf.write(p);
    }
    if (buf.isNotEmpty) chunks.add(buf.toString().trim());

    _db.execute('BEGIN IMMEDIATE;');
    try {
      for (var i = 0; i < chunks.length; i++) {
        final chunkTitle = chunks.length == 1 ? title : '$title（#${i + 1}/${chunks.length}）';
        insert(
          layer: EvaMemoryLayer.knowledge,
          title: chunkTitle,
          content: chunks[i],
          tags: tags,
          source: source,
        );
      }
      _db.execute('COMMIT;');
      return chunks.length;
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  int countAll() => (_db.select('SELECT COUNT(*) AS c FROM eva_memories').first['c'] as int?) ?? 0;

  Map<EvaMemoryLayer, int> countByLayer() {
    final out = {for (final l in EvaMemoryLayer.values) l: 0};
    for (final row in _db.select('SELECT layer, COUNT(*) AS c FROM eva_memories GROUP BY layer')) {
      final layer = EvaMemoryLayer.fromWire(row['layer'] as String);
      out[layer] = (row['c'] as int?) ?? 0;
    }
    return out;
  }

  List<EvaMemoryEntry> listRecent({EvaMemoryLayer? layer, int limit = 60}) {
    final rows = layer == null
        ? _db.select(
            'SELECT id, layer, title, content, tags, source, updated_at FROM eva_memories ORDER BY updated_at DESC LIMIT ?',
            [limit],
          )
        : _db.select(
            'SELECT id, layer, title, content, tags, source, updated_at FROM eva_memories WHERE layer = ? ORDER BY updated_at DESC LIMIT ?',
            [layer.name, limit],
          );
    return [for (final r in rows) _rowToEntry(r)];
  }

  EvaMemorySearchResult search(String query, {EvaMemoryLayer? layer, int limit = 20}) {
    final sw = Stopwatch()..start();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      final items = listRecent(layer: layer, limit: limit);
      return EvaMemorySearchResult(items: items, elapsedMs: sw.elapsedMilliseconds, usedFts5: fts5Enabled);
    }
    final terms = _queryTerms(trimmed);
    if (fts5Enabled && terms.isNotEmpty) {
      final matchExpr = terms.map((t) => '"${t.replaceAll('"', '')}"').join(' OR ');
      try {
        final rows = layer == null
            ? _db.select(
                '''
                SELECT m.id, m.layer, m.title, m.content, m.tags, m.source, m.updated_at
                FROM eva_memories_fts f
                JOIN eva_memories m ON m.id = f.rowid
                WHERE eva_memories_fts MATCH ?
                ORDER BY bm25(eva_memories_fts), m.updated_at DESC
                LIMIT ?
                ''',
                [matchExpr, limit],
              )
            : _db.select(
                '''
                SELECT m.id, m.layer, m.title, m.content, m.tags, m.source, m.updated_at
                FROM eva_memories_fts f
                JOIN eva_memories m ON m.id = f.rowid
                WHERE eva_memories_fts MATCH ? AND m.layer = ?
                ORDER BY bm25(eva_memories_fts), m.updated_at DESC
                LIMIT ?
                ''',
                [matchExpr, layer.name, limit],
              );
        return EvaMemorySearchResult(
          items: [for (final r in rows) _rowToEntry(r)],
          elapsedMs: sw.elapsedMilliseconds,
          usedFts5: true,
        );
      } catch (_) {
        // Fall through cleanly to LIKE fallback on malformed syntax.
      }
    }
    final pat = '%$trimmed%';
    final rows = layer == null
        ? _db.select(
            '''
            SELECT id, layer, title, content, tags, source, updated_at
            FROM eva_memories
            WHERE title LIKE ? OR content LIKE ? OR tags LIKE ?
            ORDER BY updated_at DESC LIMIT ?
            ''',
            [pat, pat, pat, limit],
          )
        : _db.select(
            '''
            SELECT id, layer, title, content, tags, source, updated_at
            FROM eva_memories
            WHERE layer = ? AND (title LIKE ? OR content LIKE ? OR tags LIKE ?)
            ORDER BY updated_at DESC LIMIT ?
            ''',
            [layer.name, pat, pat, pat, limit],
          );
    return EvaMemorySearchResult(
      items: [for (final r in rows) _rowToEntry(r)],
      elapsedMs: sw.elapsedMilliseconds,
      usedFts5: false,
    );
  }

  /// Transparent memory recall for the chat composer: returns top matching entries for a user prompt.
  List<EvaMemoryEntry> matchForPrompt(String prompt, {int limit = 4}) {
    if (prompt.trim().length < 2) return const [];
    return search(prompt, limit: limit).items;
  }

  static EvaMemoryEntry _rowToEntry(Row row) => EvaMemoryEntry(
    id: row['id'] as int,
    layer: EvaMemoryLayer.fromWire(row['layer'] as String),
    title: row['title'] as String,
    content: row['content'] as String,
    tags: (row['tags'] as String?) ?? '',
    source: (row['source'] as String?) ?? 'manual',
    updatedAtMs: (row['updated_at'] as int?) ?? 0,
  );

  void dispose() => _db.dispose();
}

class EvaMemoryState {
  const EvaMemoryState({
    this.ready = false,
    this.fts5Enabled = false,
    this.totalCount = 0,
    this.layerCounts = const {},
    this.recent = const [],
  });

  final bool ready;
  final bool fts5Enabled;
  final int totalCount;
  final Map<EvaMemoryLayer, int> layerCounts;
  final List<EvaMemoryEntry> recent;
}

class EvaMemoryController extends Notifier<EvaMemoryState> {
  EvaMemoryDatabase? _db;
  Future<void>? _opening;

  @override
  EvaMemoryState build() {
    ref.onDispose(() {
      _db?.dispose();
      _db = null;
    });
    _opening = _open();
    return const EvaMemoryState();
  }

  Future<void> _open() async {
    try {
      final base = await getApplicationSupportDirectory();
      final dir = await Directory('${base.path}/eva_memory').create(recursive: true);
      final db = EvaMemoryDatabase.openAt('${dir.path}/eva_memory.sqlite');
      _db = db;
      _refresh();
    } catch (_) {
      state = const EvaMemoryState(ready: true);
    }
  }

  void _refresh() {
    final db = _db;
    if (db == null) return;
    state = EvaMemoryState(
      ready: true,
      fts5Enabled: db.fts5Enabled,
      totalCount: db.countAll(),
      layerCounts: db.countByLayer(),
      recent: db.listRecent(limit: 80),
    );
  }

  Future<EvaMemorySearchResult> search(String query, {EvaMemoryLayer? layer, int limit = 30}) async {
    await _opening;
    final db = _db;
    if (db == null) return const EvaMemorySearchResult(items: [], elapsedMs: 0, usedFts5: false);
    return db.search(query, layer: layer, limit: limit);
  }

  List<EvaMemoryEntry> matchSync(String query, {int limit = 4}) {
    final db = _db;
    if (db == null) return const [];
    return db.matchForPrompt(query, limit: limit);
  }

  Future<void> add({
    required EvaMemoryLayer layer,
    required String title,
    required String content,
    String tags = '',
  }) async {
    await _opening;
    final db = _db;
    if (db == null) return;
    db.insert(layer: layer, title: title, content: content, tags: tags);
    _refresh();
  }

  Future<void> updateEntry({
    required int id,
    required EvaMemoryLayer layer,
    required String title,
    required String content,
    String tags = '',
  }) async {
    await _opening;
    final db = _db;
    if (db == null) return;
    db.update(id: id, layer: layer, title: title, content: content, tags: tags);
    _refresh();
  }

  Future<void> remove(int id) async {
    await _opening;
    final db = _db;
    if (db == null) return;
    db.delete(id);
    _refresh();
  }

  /// Picks a local UTF-8 text/Markdown file (<= 2 MB) and chunks it into the FTS5 knowledge base.
  Future<({int chunks, String? title, String? error, bool cancelled})> importLocalDocument() async {
    await _opening;
    final db = _db;
    if (db == null) return (chunks: 0, title: null, error: '本地记忆数据库尚未就绪', cancelled: false);
    try {
      final picked = await FilePicker.pickFile();
      if (picked == null) return (chunks: 0, title: null, error: null, cancelled: true);
      const maxDocBytes = 2 * 1024 * 1024;
      final builder = BytesBuilder(copy: false);
      var read = 0;
      await for (final chunk in picked.readAsByteStream()) {
        read += chunk.length;
        if (read > maxDocBytes) {
          return (chunks: 0, title: null, error: '单份文档超过 2 MB 上限', cancelled: false);
        }
        builder.add(chunk);
      }
      final text = utf8.decode(builder.takeBytes(), allowMalformed: true).trim();
      if (text.isEmpty) return (chunks: 0, title: null, error: '文档内容为空', cancelled: false);
      final chunks = db.importDocument(title: picked.name, content: text, source: picked.name);
      _refresh();
      return (chunks: chunks, title: picked.name, error: null, cancelled: false);
    } catch (e) {
      return (chunks: 0, title: null, error: '导入失败：$e', cancelled: false);
    }
  }
}

final evaMemoryProvider = NotifierProvider<EvaMemoryController, EvaMemoryState>(EvaMemoryController.new);
