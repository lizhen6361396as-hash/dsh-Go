import 'package:dsh_app/eva/eva_pack.dart';
import 'package:dsh_app/ui/eva/eva_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EvaPackManifest', () {
    test('parses valid manifest with palette and character', () {
      const json = '''
      {
        "id": "Asuka_Unit02!",
        "name": "明日香 · 贰号机",
        "version": "1.2.0",
        "character": "asuka_unit02",
        "greeting": "贰号机就绪",
        "bubbleRadius": 20,
        "palette": {
          "light": { "accentPrimary": "#C92A37" },
          "dark": { "accentPrimary": "#E63946" }
        }
      }
      ''';
      final m = EvaPackManifest.tryParse(json);
      expect(m, isNotNull);
      expect(m!.id, 'asuka_unit02');
      expect(m.name, '明日香 · 贰号机');
      expect(m.character, EvaCharacter.asuka);
      expect(m.accentLight, const Color(0xFFC92A37));
      expect(m.accentDark, const Color(0xFFE63946));
      expect(m.bubbleRadius, 20.0);
    });

    test('rejects manifest missing id or name', () {
      expect(EvaPackManifest.tryParse('{"id": "only_id"}'), isNull);
      expect(EvaPackManifest.tryParse('{"name": "only_name"}'), isNull);
      expect(EvaPackManifest.tryParse('not json'), isNull);
    });
  });

  group('EvaThemeTokens', () {
    test('resolves unified NERV ARCHIVE light and NERV COMMAND dark tokens with lerp', () {
      final light = EvaThemeTokens.resolve(EvaCharacter.asuka, isDark: false);
      final dark = EvaThemeTokens.resolve(EvaCharacter.asuka, isDark: true);

      expect(light.codeBadge, '02×00');
      expect(light.displayTitle, 'NERV // ARCHIVE');
      expect(dark.codeBadge, '02×00');
      expect(dark.displayTitle, 'NERV // COMMAND');

      final mid = light.lerp(dark, 0.5);
      expect(mid.isDark, isTrue);
      expect(mid.canvasBg, isNot(equals(light.canvasBg)));
      expect(mid.accentPrimary, isNot(equals(light.accentPrimary)));
    });
  });
}
