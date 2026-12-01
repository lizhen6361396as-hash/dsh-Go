// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): Pi's own model list, and the two questions the chat page
// asks about it — is Pi online, and may this prompt go out?
//
// Pure Dart on purpose (no Flutter, no engine): the rules live here, so the
// header, the composer and the picker cannot disagree with each other, and a
// plain `dart test` can pin them down without a phone.
//
// Wire shapes are Pi 1.7.0's (`@earendil-works/pi-coding-agent/docs/`):
//   `{"type":"get_available_models"}` -> `data.models` : Model[]
//   `{"type":"set_model","provider":P,"modelId":M}` -> `data` : Model
//   `get_state` -> `data.model` : Model, omitted when Pi has no model selected
// A Model object is `{id, name, api, provider, baseUrl, reasoning, input[],
// contextWindow, maxTokens, cost{}}` (rpc-commands.md § Model object).
library;

/// One configured model, as Pi reports it.
///
/// Only what a picker and a status line need: the identity to send back in
/// `set_model`, a label, and whether the model can take images (Pi mode sends
/// text only today, so this is a description, not a promise).
class PiModel {
  const PiModel({
    required this.provider,
    required this.id,
    this.name,
    this.api,
    this.reasoning = false,
    this.inputs = const <String>[],
    this.contextWindow,
    this.maxTokens,
  });

  /// Reads one Model object. Returns null when the record carries no usable
  /// identity: `set_model` needs both `provider` and `modelId`, so a model
  /// without them could never be selected.
  static PiModel? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final Object? provider = json['provider'];
    final Object? id = json['id'] ?? json['modelId'];
    if (provider is! String || id is! String) return null;
    final Object? name = json['name'];
    final Object? api = json['api'];
    final Object? reasoning = json['reasoning'];
    final Object? contextWindow = json['contextWindow'];
    final Object? maxTokens = json['maxTokens'];
    final List<String> inputs = switch (json['input']) {
      final List<dynamic> list => list.whereType<String>().toList(growable: false),
      _ => const <String>[],
    };
    final PiModel model = PiModel(
      provider: provider,
      id: id,
      name: name is String && name.trim().isNotEmpty ? name : null,
      api: api is String && api.isNotEmpty ? api : null,
      reasoning: reasoning == true,
      inputs: inputs,
      contextWindow: contextWindow is int ? contextWindow : null,
      maxTokens: maxTokens is int ? maxTokens : null,
    );
    return model.isUsable ? model : null;
  }

  /// Reads `data.models` out of a `get_available_models` response.
  static List<PiModel> parseList(Object? models) {
    if (models is! List) return const <PiModel>[];
    final List<PiModel> parsed = <PiModel>[];
    for (final Object? entry in models) {
      final PiModel? model = tryParse(entry);
      if (model != null) parsed.add(model);
    }
    return List<PiModel>.unmodifiable(parsed);
  }

  final String provider;
  final String id;

  /// Display name; Pi sends one for catalog models, custom endpoints may not.
  final String? name;

  /// Wire API family (`anthropic-messages`, `openai-completions`, …).
  final String? api;
  final bool reasoning;

  /// `["text"]`, `["text","image"]`.
  final List<String> inputs;
  final int? contextWindow;
  final int? maxTokens;

  /// `set_model` needs a real provider and model id; `unknown` is Pi's way of
  /// saying "nothing selected", not a model one can select.
  bool get isUsable => provider.isNotEmpty && id.isNotEmpty && provider != 'unknown' && id != 'unknown';

  /// Identity across the list and the session state.
  String get key => '$provider/$id';

  /// What the pill says: the model's name, else its id.
  String get label {
    final String? shown = name?.trim();
    return shown == null || shown.isEmpty ? id : shown;
  }

  bool get supportsImages => inputs.contains('image');

  @override
  bool operator ==(Object other) => other is PiModel && other.provider == provider && other.id == id;

  @override
  int get hashCode => Object.hash(provider, id);

  @override
  String toString() => 'PiModel($key${name == null ? '' : ', $name'})';
}

/// What a picker has to show.
enum PiModelAvailability {
  /// Pi is not up: still starting, closed, or failed. Nothing is being read, so
  /// this is *not* "loading" — a spinner here would never stop on its own.
  offline,

  /// Pi is connected and its list read is still in flight: the one state that
  /// may say "reading Pi's models".
  loading,

  /// Pi is connected and its config has at least one model.
  ready,

  /// Pi answered, but its own config has no model: connected, nothing to pick.
  /// This is a state of its own — not a failure, and not "ready to send".
  empty,

  /// Pi is connected but `get_available_models` failed: the list is unknown.
  failed,
}

/// The picker's state, from Pi's phase and the last list read.
///
/// [loaded] is "a list read came back (success or failure)" — [PiSession.modelsLoaded].
/// Without it, "connected but the read is still out" is indistinguishable from
/// "connected and Pi has no model", and the pill either lies or spins.
PiModelAvailability piModelAvailability({
  required bool ready,
  required bool loaded,
  required List<PiModel> models,
  required String? error,
}) {
  // Pi is not up (starting, closed, failed): no read is in flight and nothing
  // can be picked, so neither "loading" nor a remembered model is claimed here.
  if (!ready) return PiModelAvailability.offline;
  if (models.isNotEmpty) return PiModelAvailability.ready;
  // Connected, read still out: the only honest "loading".
  if (!loaded) return PiModelAvailability.loading;
  return error == null ? PiModelAvailability.empty : PiModelAvailability.failed;
}

/// Why a prompt cannot go out yet; null when it can.
enum PiSendBlock {
  /// Pi never answered `get_state` (closed, starting, crashed).
  notReady,

  /// Pi's own conversation cannot be vouched for (a switch that timed out, or a
  /// success it could not confirm): nothing is sent into a conversation nobody
  /// can name. Restarting Pi is the way back.
  unverified,

  /// A conversation handover is running: the conversation on screen is not the
  /// one Pi is being given yet, so nothing is sent.
  handover,

  /// Pi is connected and has no model at all: nothing to send with.
  noModels,

  /// Pi has models to offer but none is selected yet.
  noModelSelected,
}

/// The single rule the composer, the send button and the header share.
///
/// A current model is enough on its own: Pi reports it from `get_state`, so a
/// prompt works even when the list could not be read.
///
/// A running turn is **not** a block. Pi's protocol takes a second prompt while
/// one streams and queues it with `streamingBehavior: 'steer'`, which is exactly
/// what 插话 (interjecting into a turn in progress) is; the send path reuses the
/// open turn instead of opening a second one (`PiModeController._openTurn`). The
/// `streaming` case this rule used to return was the only thing that made a
/// mid-turn message impossible.
PiSendBlock? piSendBlock({
  required bool ready,
  required List<PiModel> models,
  required PiModel? currentModel,
  bool diverged = false,
  bool handover = false,
}) {
  // Fail-closed first: a Pi that answered can still be holding a conversation
  // this app cannot name, and a prompt must not go into it.
  if (diverged) return PiSendBlock.unverified;
  if (handover) return PiSendBlock.handover;
  if (!ready) return PiSendBlock.notReady;
  if (currentModel != null) return null;
  return models.isEmpty ? PiSendBlock.noModels : PiSendBlock.noModelSelected;
}

/// Which kernel the chat header is describing.
///
/// `online` is only ever reached through Pi's own `get_state` answer: nothing
/// about the DSH engine, its connection or its runtime is read to decide this,
/// so a running DSH engine can never make Pi look online.
enum PiKernel { offline, starting, online, failed }

PiKernel piKernelOf({required bool connecting, required bool ready, required bool failed}) {
  if (ready) return PiKernel.online;
  if (connecting) return PiKernel.starting;
  return failed ? PiKernel.failed : PiKernel.offline;
}
