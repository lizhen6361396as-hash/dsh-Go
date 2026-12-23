import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_theme.dart';

const _asukaCardAvatar = 'assets/eva/asuka-avatar.jpg';
const _reiCardAvatar = 'assets/eva/rei-avatar.jpg';
const _nervCardAvatar = 'assets/eva/nerv-avatar.jpg';

/// Character preview card used by command drawer, appearance settings, and capabilities page.
class EvaCharacterPreviewCard extends StatelessWidget {
  const EvaCharacterPreviewCard({
    super.key,
    required this.character,
    required this.selected,
    required this.isDark,
    required this.onTap,
    this.compactHorizontal = false,
  });

  final EvaCharacter character;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;
  final bool compactHorizontal;

  String get _asset => switch (character) {
    EvaCharacter.asuka => _asukaCardAvatar,
    EvaCharacter.rei => _reiCardAvatar,
    EvaCharacter.nerv => _nervCardAvatar,
  };

  @override
  Widget build(BuildContext context) {
    final tokens = EvaThemeTokens.resolve(character, isDark: isDark);
    final label = EvaThemeTokens.characterLabel(character);
    final shortLabel = EvaThemeTokens.characterShortLabel(character);

    final previewThumb = ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.sceneTop, tokens.sceneBottom],
              ),
            ),
          ),
          Image.asset(
            _asset,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            cacheWidth: 320,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => Center(
              child: Icon(Icons.auto_awesome_rounded, color: tokens.accentPrimary),
            ),
          ),
          Positioned(
            left: 5,
            right: 5,
            bottom: 4,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.56),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  tokens.codeBadge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final content = compactHorizontal
        ? Row(
            children: [
              SizedBox(width: 68, height: 52, child: previewThumb),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.8,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? tokens.accentPrimary : tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tokens.emptySubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.2, color: tokens.textSecondary),
                    ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check_circle_rounded, size: 18, color: tokens.accentPrimary),
              ],
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 76, width: double.infinity, child: previewThumb),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded, size: 13, color: tokens.accentPrimary),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Text(
                      shortLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? tokens.accentPrimary : tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );

    return Semantics(
      button: true,
      selected: selected,
      label: 'EVA 角色，$label',
      hint: selected ? '当前已选中' : '点击切换为此角色主题',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Ink(
              padding: compactHorizontal ? const EdgeInsets.all(10) : const EdgeInsets.fromLTRB(8, 8, 8, 9),
              decoration: BoxDecoration(
                color: selected
                    ? tokens.accentPrimary.withValues(alpha: isDark ? 0.20 : 0.10)
                    : tokens.surfaceSoft,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? tokens.accentPrimary : tokens.hairline,
                  width: selected ? 1.5 : 0.8,
                ),
              ),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
