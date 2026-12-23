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
    test('resolves all three personas and supports ThemeExtension lerp', () {
      final asuka = EvaThemeTokens.resolve(EvaCharacter.asuka, isDark: true);
      final rei = EvaThemeTokens.resolve(EvaCharacter.rei, isDark: true);
      final nerv = EvaThemeTokens.resolve(EvaCharacter.nerv, isDark: false);

      expect(asuka.codeBadge, 'UNIT-02');
      expect(rei.codeBadge, 'UNIT-00');
      expect(nerv.codeBadge, 'MAGI · 03');

      final mid = asuka.lerp(rei, 0.5);
      expect(mid.character, EvaCharacter.rei);
      expect(mid.accentPrimary, isNot(equals(asuka.accentPrimary)));
    });
  });
}
