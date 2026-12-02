import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Fixed for this build. Keep Pi preferences, history and implementation for
/// re-enablement. Android enforces the same policy in its native PiModeAvailability.
/// Legacy Pi tests can override the provider without enabling it in the app.
final piModeAvailableProvider = Provider<bool>((ref) => false);
