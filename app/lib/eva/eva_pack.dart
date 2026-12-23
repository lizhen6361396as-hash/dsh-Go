import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// Eight unified character expression slots defined by the .evapack standard.
enum EvaExpressionMood { idle, think, work, done, error, alert, compact, sleep }

/// Supported built-in EVA persona presets.
enum EvaCharacter { asuka, rei, nerv }

/// Parsed manifest.json inside a `.evapack` archive.
class EvaPackManifest {
  const EvaPackManifest({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    this.author = '',
    this.character = EvaCharacter.asuka,
    this.greeting,
    this.subtitle,
    this.accentLight,
    this.accentDark,
    this.bubbleRadius,
    this.iconAlias,
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final EvaCharacter character;
  final String? greeting;
  final String? subtitle;
  final Color? accentLight;
  final Color? accentDark;
  final double? bubbleRadius;
  final String? iconAlias;

  static EvaPackManifest? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final id = _safeId((decoded['id'] ?? '').toString());
      final name = (decoded['name'] ?? '').toString().trim();
      if (id.isEmpty || name.isEmpty) return null;
      final charName = (decoded['character'] ?? '').toString().trim().toLowerCase();
      final character = switch (charName) {
        'rei' || 'rei_unit00' || 'unit00' => EvaCharacter.rei,
        'nerv' || 'nerv_magi' || 'magi' => EvaCharacter.nerv,
        _ => EvaCharacter.asuka,
      };
      final palette = decoded['palette'] is Map<String, dynamic> ? decoded['palette'] as Map<String, dynamic> : null;
      final lightMap = palette?['light'] is Map<String, dynamic> ? palette!['light'] as Map<String, dynamic> : null;
      final darkMap = palette?['dark'] is Map<String, dynamic> ? palette!['dark'] as Map<String, dynamic> : null;
      final radiusNum = decoded['bubbleRadius'];
      return EvaPackManifest(
        id: id,
        name: name,
        version: (decoded['version'] ?? '1.0.0').toString().trim(),
        author: (decoded['author'] ?? '').toString().trim(),
        character: character,
        greeting: _nonEmpty(decoded['greeting'] ?? decoded['emptyGreeting']),
        subtitle: _nonEmpty(decoded['subtitle'] ?? decoded['emptySubtitle']),
        accentLight: _parseHexColor(lightMap?['accentPrimary'] ?? lightMap?['accent'] ?? decoded['accentLight']),
        accentDark: _parseHexColor(darkMap?['accentPrimary'] ?? darkMap?['accent'] ?? decoded['accentDark']),
        bubbleRadius: radiusNum is num ? radiusNum.toDouble().clamp(8.0, 28.0) : null,
        iconAlias: _nonEmpty(decoded['iconAlias']),
      );
    } catch (_) {
      return null;
    }
  }

  static String _safeId(String input) =>
      input.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '');

  static String? _nonEmpty(Object? raw) {
    final s = raw?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  static Color? _parseHexColor(Object? raw) {
    if (raw is int) return Color(raw);
    final s = raw?.toString().trim();
    if (s == null || s.isEmpty) return null;
    final clean = s.replaceFirst('#', '').replaceFirst('0x', '').replaceFirst('0X', '');
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      return v == null ? null : Color(v);
    }
    if (clean.length == 8) {
      final v = int.tryParse(clean, radix: 16);
      return v == null ? null : Color(v);
    }
    return null;
  }
}

/// An installed `.evapack` stored safely under `<app support>/evapacks/<id>/`.
class InstalledEvaPack {
  const InstalledEvaPack({
    required this.manifest,
    required this.rootDir,
    this.splashBgPath,
    this.wallpaperLightPath,
    this.wallpaperDarkPath,
    this.portraitWelcomePath,
    this.avatarMainPath,
    this.expressions = const {},
    this.petPackPath,
    this.totalBytes = 0,
  });

  final EvaPackManifest manifest;
  final String rootDir;
  final String? splashBgPath;
  final String? wallpaperLightPath;
  final String? wallpaperDarkPath;
  final String? portraitWelcomePath;
  final String? avatarMainPath;
  final Map<EvaExpressionMood, String> expressions;
  final String? petPackPath;
  final int totalBytes;

  String get id => manifest.id;
  String get name => manifest.name;

  String? wallpaperFor({required bool isDark}) => isDark ? (wallpaperDarkPath ?? wallpaperLightPath) : (wallpaperLightPath ?? wallpaperDarkPath);

  String? expressionFor(EvaExpressionMood mood) => expressions[mood] ?? avatarMainPath;

  String get assetSummary {
    final parts = <String>[
      if (wallpaperLightPath != null || wallpaperDarkPath != null) '昼夜场景',
      if (portraitWelcomePath != null) '欢迎立绘',
      if (avatarMainPath != null) '主头像',
      if (expressions.isNotEmpty) '${expressions.length}态情绪',
      if (petPackPath != null) '伴侣包',
    ];
    return parts.isEmpty ? '纯色板配置' : parts.join(' · ');
  }
}

class EvaPackImportResult {
  const EvaPackImportResult({this.pack, this.error, this.cancelled = false});

  final InstalledEvaPack? pack;
  final String? error;
  final bool cancelled;

  bool get ok => pack != null;
}

/// Manages local `.evapack` archives (<= 8 MB each, Zip-Slip protected, offline first).
class EvaPackRepository {
  /// Hard archive budget from the blueprint (<= 8 MB per pack).
  static const maxPackBytes = 8 * 1024 * 1024;
  static const _maxExtractedBytes = 16 * 1024 * 1024;
  static const _imageExts = ['.webp', '.png', '.jpg', '.jpeg'];

  static Future<Directory> rootDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/evapacks').create(recursive: true);
  }

  static Future<List<InstalledEvaPack>> listInstalled() async {
    try {
      final root = await rootDirectory();
      if (!root.existsSync()) return const [];
      final out = <InstalledEvaPack>[];
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final loaded = _loadDirectory(entity);
        if (loaded != null) out.add(loaded);
      }
      out.sort((a, b) => a.name.compareTo(b.name));
      return out;
    } catch (_) {
      return const [];
    }
  }

  static InstalledEvaPack? _loadDirectory(Directory dir) {
    final manifestFile = File('${dir.path}/manifest.json');
    if (!manifestFile.existsSync()) return null;
    final manifest = EvaPackManifest.tryParse(manifestFile.readAsStringSync());
    if (manifest == null) return null;

    String? pick(String stem) {
      for (final ext in _imageExts) {
        final f = File('${dir.path}/$stem$ext');
        if (f.existsSync()) return f.path;
      }
      return null;
    }

    final expressions = <EvaExpressionMood, String>{};
    for (final mood in EvaExpressionMood.values) {
      final path = pick('expressions/${mood.name}');
      if (path != null) expressions[mood] = path;
    }

    final petFile = File('${dir.path}/pet_pack.zip');
    var total = 0;
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) total += entity.lengthSync();
      }
    } catch (_) {}

    return InstalledEvaPack(
      manifest: manifest,
      rootDir: dir.path,
      splashBgPath: pick('splash_bg'),
      wallpaperLightPath: pick('wallpaper_light'),
      wallpaperDarkPath: pick('wallpaper_dark'),
      portraitWelcomePath: pick('portrait_welcome'),
      avatarMainPath: pick('avatar_main'),
      expressions: Map.unmodifiable(expressions),
      petPackPath: petFile.existsSync() ? petFile.path : null,
      totalBytes: total,
    );
  }

  /// Opens the system file picker for a `.evapack` (or `.zip`) archive and installs it.
  static Future<EvaPackImportResult> pickAndImport() async {
    try {
      final picked = await FilePicker.pickFile();
      if (picked == null) return const EvaPackImportResult(cancelled: true);
      final metaLength = picked.lengthSync();
      if (metaLength != null && metaLength > maxPackBytes) {
        return const EvaPackImportResult(error: '主题包超过 8 MB 规范上限，请压缩素材后重试');
      }
      final builder = BytesBuilder(copy: false);
      var read = 0;
      await for (final chunk in picked.readAsByteStream()) {
        read += chunk.length;
        if (read > maxPackBytes) {
          return const EvaPackImportResult(error: '主题包超过 8 MB 规范上限，已中止读取');
        }
        builder.add(chunk);
      }
      return await importBytes(builder.takeBytes());
    } catch (e) {
      return EvaPackImportResult(error: '导入 .evapack 失败：$e');
    }
  }

  static Future<EvaPackImportResult> importBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return const EvaPackImportResult(error: '空文件，无法导入');
    if (bytes.length > maxPackBytes) {
      return const EvaPackImportResult(error: '主题包超过 8 MB 上限');
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      return const EvaPackImportResult(error: '不是有效的 .evapack / ZIP 压缩包');
    }

    // Support both flat root (`manifest.json`) and single top-level folder (`pack/manifest.json`).
    String prefix = '';
    ArchiveFile? manifestEntry;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      if (normalized == 'manifest.json') {
        manifestEntry = entry;
        prefix = '';
        break;
      }
      if (normalized.endsWith('/manifest.json') && normalized.split('/').length == 2) {
        manifestEntry = entry;
        prefix = '${normalized.split('/').first}/';
      }
    }
    if (manifestEntry == null) {
      return const EvaPackImportResult(error: '压缩包缺少 manifest.json，请按 .evapack 规范打包');
    }
    final manifestRaw = utf8.decode(manifestEntry.content as List<int>, allowMalformed: false);
    final manifest = EvaPackManifest.tryParse(manifestRaw);
    if (manifest == null) {
      return const EvaPackImportResult(error: 'manifest.json 格式无效（必须包含合法的 id 与 name）');
    }

    final root = await rootDirectory();
    final targetDir = Directory('${root.path}/${manifest.id}');
    final stagingDir = Directory('${root.path}/.${manifest.id}.${DateTime.now().millisecondsSinceEpoch}.tmp');
    try {
      await stagingDir.create(recursive: true);
      var extractedTotal = 0;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        var rel = entry.name.replaceAll('\\', '/');
        if (prefix.isNotEmpty) {
          if (!rel.startsWith(prefix)) continue;
          rel = rel.substring(prefix.length);
        }
        if (rel.isEmpty || rel.startsWith('/') || rel.contains('..') || rel.startsWith('__MACOSX/')) {
          continue;
        }
        final data = entry.content as List<int>;
        extractedTotal += data.length;
        if (extractedTotal > _maxExtractedBytes) {
          throw const FormatException('解压后总大小超过 16 MB 安全上限');
        }
        final outFile = File('${stagingDir.path}/$rel');
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(data, flush: true);
      }
      if (targetDir.existsSync()) {
        await targetDir.delete(recursive: true);
      }
      await stagingDir.rename(targetDir.path);
      final installed = _loadDirectory(targetDir);
      if (installed == null) {
        return const EvaPackImportResult(error: '安装后校验失败，请检查 manifest.json');
      }
      return EvaPackImportResult(pack: installed);
    } catch (e) {
      try {
        if (stagingDir.existsSync()) await stagingDir.delete(recursive: true);
      } catch (_) {}
      return EvaPackImportResult(error: '解包失败：$e');
    }
  }

  static Future<void> removePack(String id) async {
    final safe = EvaPackManifest._safeId(id);
    if (safe.isEmpty) return;
    try {
      final root = await rootDirectory();
      final dir = Directory('${root.path}/$safe');
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// Zero-friction prompt & manifest specification for Xinghui offline workshop.
  static String xinghuiPromptTemplate(EvaCharacter character) {
    final (packId, packName, artGuide, accentLight, accentDark) = switch (character) {
      EvaCharacter.asuka => (
        'asuka_unit02',
        '明日香 · 贰号机',
        '新剧场版赛璐璐清透平涂，成熟修长日漫比例（非幼齿Q版），暖绯红橙黄昏光 + 炭黑暗部 + 统一细描边；竖屏壁纸主体落在下 1/3 偏右，上 2/3 保留柔和晚霞天空负空间用于聊天文字阅读',
        '#C92A37',
        '#E63946',
      ),
      EvaCharacter.rei => (
        'rei_unit00',
        '绫波丽 · 零号机',
        '新剧场版赛璐璐清透平涂，清冷疏离成熟日漫比例（非幼齿Q版），月夜冰蓝空气感场景光 + 瓷白高光 + 统一细描边；竖屏壁纸主体落在下 1/3 偏右，上 2/3 保留纯净月夜负空间用于聊天文字阅读',
        '#0284C7',
        '#38BDF8',
      ),
      EvaCharacter.nerv => (
        'nerv_magi',
        'NERV 综合指挥',
        '新剧场版 MAGI 战术中枢风格，深石墨蓝建筑光影 + 琥珀金精密仪表微光 + 青绿极简几何线条；中央阅读区保持干净暗纹无高反差干扰',
        '#B45309',
        '#F0B43C',
      ),
    };
    return '''【星绘 .evapack 统一画风制作规范（$packName）】
1. 画风母版：$artGuide
2. 目录结构（打包为 ZIP 后改后缀 .evapack，总大小 <= 8 MB）：
   - manifest.json
   - wallpaper_light.webp (1080x2400) / wallpaper_dark.webp (1080x2400)
   - portrait_welcome.webp (1080x1440 羽化半身立绘)
   - avatar_main.webp (512x512 主头像)
   - expressions/{idle,think,work,done,error,alert,compact,sleep}.webp (256x256 8态情绪差分)
3. manifest.json 示例：
{
  "id": "$packId",
  "name": "$packName",
  "version": "1.0.0",
  "character": "${character.name}",
  "greeting": "指令链路已同步，请下达任务",
  "subtitle": "星绘定制主题包 · 护眼阅读安全区已启用",
  "palette": {
    "light": { "accentPrimary": "$accentLight" },
    "dark": { "accentPrimary": "$accentDark" }
  }
}''';
  }
}
