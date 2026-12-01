// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): what the chat page shows while Pi is the engine.
//
// A plain projection of Pi's own session into the values the chat chrome needs
// (title, running, kernel status, models, notice, error) plus the message rows,
// already translated into dsh view models by `pi_chat_projection.dart`.
//
// This provider is deliberately NOT `chatProvider`: nothing here reads or
// builds a DSH controller, subscribes to a DSH session, or hands the synthetic
// [piChatKey] to the engine. The chat page swaps its message list for
// [PiChatView] and its header/composer values for these.
//
// The kernel line is decided from Pi's own answer only ([PiKernel]): a running
// DSH engine, a connected Host or a warm runtime can never make Pi look online.
library;

import 'package:dsh_client/dsh_client.dart' show ChatItem;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pi_core/chat/chat_models.dart' as pi;
import '../pi_core/chat/pi_models.dart';
import 'pi_chat_projection.dart';
import 'pi_engine.dart';
import 'pi_mode_controller.dart';

class PiChatSnapshot {
  const PiChatSnapshot({
    required this.items,
    required this.running,
    required this.phase,
    required this.ready,
    required this.modelLabel,
    required this.notice,
    required this.error,
    this.models = const <PiModel>[],
    this.currentModel,
    this.modelsError,
    this.modelsLoaded = false,
    this.switchingModel = false,
    this.conversationId = '',
    this.restored = false,
    this.conversationTitle,
    this.keptConversations = 0,
    this.canAttach = false,
    this.acceptsImages = false,
    this.context = PiContext.live,
    this.contextMessages = 0,
    this.contextFailure,
    this.needsContextConsent = false,
    this.contextStaged = 0,
    this.contextDropped = 0,
    this.diverged = false,
    this.handover = false,
  });

  /// Pi's messages as the chat's own row models.
  final List<ChatItem> items;
  final bool running;
  final PiModePhase phase;

  /// Pi answered `get_state`: prompts go through (once a model is set).
  final bool ready;

  /// `provider/model` as Pi reports it, or null.
  final String? modelLabel;

  /// A transient line ("restarted", "records lost").
  final String? notice;

  /// Why Pi is not usable (a crash, a failed connect), or null.
  final String? error;

  /// Pi's own model list, as last read.
  final List<PiModel> models;

  /// The model Pi is using, or null when Pi has none selected.
  final PiModel? currentModel;

  /// Why the last model-list read failed, or null.
  final String? modelsError;

  /// True once a list read came back (success or failure). False while the one
  /// `get_available_models` a connect fires is still out — and forever, when Pi
  /// never got up.
  final bool modelsLoaded;

  /// A `set_model` is in flight.
  final bool switchingModel;

  /// This build's bridge can stage attachments (contract v4) and Pi is up.
  final bool canAttach;

  /// Pi's selected model declares image input (`input` contains `image`).
  /// False means an image would be replaced by a placeholder, so the composer
  /// says so instead of sending one.
  final bool acceptsImages;

  /// The kept Pi conversation these rows belong to (the app's own id).
  final String conversationId;

  /// True while the rows came from this device's store rather than a live Pi:
  /// history the person can read, which Pi itself does not remember.
  final bool restored;

  /// The first thing asked in this conversation, or null.
  final String? conversationTitle;

  /// How many conversations this device kept for Pi 模式.
  final int keptConversations;

  /// History kept from an earlier run, still readable (Pi may be offline).
  bool get hasKeptHistory => restored && items.isNotEmpty;

  /// Where the rows stand with Pi's own context (see [PiContext]).
  final PiContext context;

  /// How many messages Pi confirmed it loaded.
  final int contextMessages;

  /// Why the kept history could not be loaded into Pi, or null.
  final String? contextFailure;

  /// A prompt would go out without the rows above it: ask first.
  final bool needsContextConsent;

  /// Messages staged for Pi (user/assistant text only).
  final int contextStaged;

  /// Older messages left out to stay inside the staging byte ceiling.
  final int contextDropped;

  /// Pi's own conversation cannot be vouched for (a switch that timed out, or a
  /// success it could not confirm): sending is refused until Pi is restarted.
  final bool diverged;

  /// A conversation handover is running: the page is mid-switch, so the send key
  /// is off and the drawer's rows are not tappable.
  final bool handover;

  /// What Pi loaded is not the whole conversation.
  bool get contextTruncated => contextDropped > 0;

  /// The rows are this device's copy only: Pi does not have them.
  bool get historyOnly => context == PiContext.historyOnly;

  /// Pi loaded these rows, so a prompt goes out with them.
  bool get contextLoaded => context == PiContext.loaded;

  bool get failed => phase == PiModePhase.failed;

  bool get connecting => phase == PiModePhase.connecting;

  /// Something to look at: the transcript survived a close or a crash.
  bool get hasContent => items.isNotEmpty;

  /// Which kernel this header is describing — Pi only, never DSH.
  PiKernel get kernel => piKernelOf(connecting: connecting, ready: ready, failed: failed);

  /// offline / loading / ready / empty / failed, for the picker.
  ///
  /// "loading" only while Pi is up and its list read is still out: a kernel that
  /// failed or closed is not fetching anything, and the model pill must not sit
  /// on 「正在读取 Pi 的模型列表…」 for it.
  PiModelAvailability get availability => piModelAvailability(
    ready: ready,
    loaded: modelsLoaded,
    models: models,
    error: modelsError,
  );

  /// Pi is connected but its own config offers no model: a state of its own,
  /// not a failure and not "ready to send".
  bool get connectedWithoutModels => ready && availability == PiModelAvailability.empty;

  /// Why a prompt cannot go out yet; null when it can.
  ///
  /// [running] is not part of the rule: a message sent while an answer streams is
  /// a steer into the same turn (插话), not a blocked send.
  PiSendBlock? get sendBlock => piSendBlock(
    ready: ready,
    models: models,
    currentModel: currentModel,
    diverged: diverged,
    handover: handover,
  );

  /// True when the composer may send right now.
  ///
  /// [needsContextConsent] is not part of this on purpose: the send key stays
  /// live, and the tap asks the question (chat page) instead of leaving a
  /// disabled key with no explanation.
  bool get canSend => sendBlock == null;

  /// True when the model pill opens the picker (there is something to pick, or
  /// Pi could not be asked and the person may retry).
  bool get canPickModel =>
      ready && (models.isNotEmpty || availability == PiModelAvailability.failed);
}

/// One snapshot per Pi change; cheap to rebuild, the transcript is small.
final piChatProvider = Provider<PiChatSnapshot>((ref) {
  ref.watch(piModeUpdatesProvider);
  final pi.ChatTranscript transcript = piMode.transcript;
  return PiChatSnapshot(
    items: PiChatProjection.items(transcript),
    running: transcript.streaming,
    phase: piMode.phase,
    ready: piMode.isReady,
    modelLabel: piMode.modelLabel,
    notice: piMode.banner,
    error: piMode.failure,
    models: piMode.models,
    currentModel: piMode.currentModel,
    modelsError: piMode.modelsError,
    modelsLoaded: piMode.modelsLoaded,
    switchingModel: piMode.switchingModel,
    conversationId: piMode.conversationId,
    restored: piMode.restoredFromStore,
    conversationTitle: piMode.conversationTitle,
    keptConversations: piMode.conversations.length,
    canAttach: piMode.canAttach,
    acceptsImages: piMode.acceptsImages,
    context: piMode.context,
    contextMessages: piMode.contextMessages,
    contextFailure: piMode.contextFailure,
    needsContextConsent: piMode.needsContextConsent,
    contextStaged: piMode.contextStaged,
    contextDropped: piMode.contextDropped,
    diverged: piMode.nativeDiverged,
    handover: piMode.handoverRunning,
  );
});
