import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/agent_known_state.dart';
import '../state/hosts_state.dart';

/// Cached historical session from an external agent (Antigravity / Claude / Codex / OpenCode)
/// read passively from local [SharedPreferences] written by `AgentSessionsController`.
///
/// Strictly NEVER invokes or wakes `agy acp` or any external agent CLI process in the background
/// (100% compliant with zero silent standby/prewarm rules).
@immutable
class EvaCachedAgentSession {
  const EvaCachedAgentSession({
    required this.backendId,
    required this.backendLabel,
    required this.session,
  });

  final String backendId;
  final String backendLabel;
  final AgentSessionSummary session;
}

const _agentSessionsPrefPrefix = 'agent_sessions_v1';

/// Passively loads locally cached session summaries for every known external agent on the
/// active host so dormant Antigravity / Claude / Codex / OpenCode conversations appear
/// directly in the unified QQ9 message inbox without spawning any backend process.
final evaCachedAgentSessionsProvider = FutureProvider.autoDispose<List<EvaCachedAgentSession>>((ref) async {
  final host = ref.watch(activeHostProvider);
  final agents = ref.watch(knownAgentsProvider);
  if (agents.isEmpty) return const [];

  final prefs = await SharedPreferences.getInstance();
  final out = <EvaCachedAgentSession>[];

  for (final agent in agents) {
    final prefKey = '$_agentSessionsPrefPrefix.${host.kind.name}.${host.id}.${agent.id}';
    final raw = prefs.getString(prefKey);
    if (raw == null || raw.isEmpty) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) continue;
      final seenIds = <String>{};
      for (final folderEntry in decoded.values) {
        if (folderEntry is! Map) continue;
        final rows = folderEntry['rows'];
        if (rows is! List) continue;
        for (final row in rows) {
          if (row is! Map) continue;
          final summary = AgentSessionSummary.fromJson(Map<String, dynamic>.from(row));
          if (summary.id.isEmpty || !seenIds.add(summary.id)) continue;
          out.add(EvaCachedAgentSession(
            backendId: agent.id,
            backendLabel: agent.label,
            session: summary,
          ));
        }
      }
    } catch (_) {
      // Ignore malformed cache entries gracefully.
    }
  }

  out.sort((a, b) {
    final ta = a.session.updatedAt?.millisecondsSinceEpoch ?? 0;
    final tb = b.session.updatedAt?.millisecondsSinceEpoch ?? 0;
    return tb.compareTo(ta);
  });
  return out;
});
