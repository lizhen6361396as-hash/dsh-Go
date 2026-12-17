import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_lock_state.dart';

/// 盖在 App 最上层的 4 位 PIN 锁屏；只有启用且已上锁时才有内容。
class AppLockOverlay extends ConsumerStatefulWidget {
  const AppLockOverlay({super.key});

  @override
  ConsumerState<AppLockOverlay> createState() => _AppLockOverlayState();
}

class _AppLockOverlayState extends ConsumerState<AppLockOverlay> with WidgetsBindingObserver {
  String _entry = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      ref.read(appLockProvider.notifier).lockNow();
      if (mounted && (_entry.isNotEmpty || _error != null)) {
        setState(() {
          _entry = '';
          _error = null;
        });
      }
    }
  }

  void _press(String key) {
    if (key == 'back') {
      if (_entry.isEmpty) return;
      setState(() {
        _entry = _entry.substring(0, _entry.length - 1);
        _error = null;
      });
      return;
    }
    if (_entry.length >= 4) return;
    final next = _entry + key;
    if (next.length < 4) {
      setState(() {
        _entry = next;
        _error = null;
      });
      return;
    }
    final ok = ref.read(appLockProvider.notifier).unlock(next);
    if (ok) {
      setState(() {
        _entry = '';
        _error = null;
      });
    } else {
      setState(() {
        _entry = '';
        _error = '密码不对，再试一次';
      });
      HapticFeedback.lightImpact();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    if (!lock.loaded || !lock.enabled || !lock.locked) return const IgnorePointer(child: SizedBox.shrink());
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopScope(
      canPop: false,
      child: Material(
        color: scheme.surface,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 38, color: scheme.primary),
                    const SizedBox(height: 14),
                    Text('应用锁', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text('输入 4 位密码', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 22),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < 4; i++)
                          Container(
                            width: 14,
                            height: 14,
                            margin: const EdgeInsets.symmetric(horizontal: 7),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i < _entry.length ? scheme.primary : scheme.outlineVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 22,
                      child: Text(
                        _error ?? '',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final row in const [
                      ['1', '2', '3'],
                      ['4', '5', '6'],
                      ['7', '8', '9'],
                      ['', '0', 'back'],
                    ])
                      Row(
                        children: [
                          for (final key in row)
                            Expanded(
                              child: key.isEmpty
                                  ? const SizedBox(height: 64)
                                  : _KeyButton(
                                      label: key == 'back' ? '⌫' : key,
                                      onTap: () => _press(key),
                                    ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyButton extends StatelessWidget {
  const _KeyButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 64,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Center(child: Text(label, style: TextStyle(fontSize: 24, color: scheme.onSurface))),
      ),
    );
  }
}
