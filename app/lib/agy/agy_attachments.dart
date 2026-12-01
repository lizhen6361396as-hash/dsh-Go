// agy: pictures in the composer, and the one wire shape they ride in.
//
// The model, the limits and the gating all live here so the widget layer stays a drawing layer.
// Three rules shape this file:
//
//  * **only pictures, and only when the agent said so.** ACP's `promptCapabilities.image` is the
//    agent's claim that its prompts may carry image blocks; before it is present there is nothing
//    to offer, and after it is false there is nothing to send. Other content kinds (audio,
//    embedded resources) are deliberately absent: agy 1.5.21 advertises `audio: false`, and a
//    block a person cannot see is not a feature.
//  * **reuse DSH's own picking, not a second copy.** [DraftAttachment], its signature sniffing
//    (`inlineImageType`), its byte accounting and its picker (`AttachmentPicker`) are the app's
//    own; agy only adds the transport rule and its own, tighter, budget.
//  * **nothing is sent that a failure could not preserve.** The tray hands the page a plain list,
//    the page only clears it once the controller accepted the turn, so a refused send leaves every
//    picture exactly where the person left it.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/attachments.dart';
import 'agy_wire.dart';

/// Most pictures one agy prompt may carry — the same ceiling the DSH tray uses, so the two
/// composers cannot disagree about what "too many" means.
const int agyMaxImages = maxAttachments;

/// Decoded bytes one picture may hold. The picker already re-encodes every pick at most 2560 px
/// and quality 88 (`DeviceAttachmentPicker`), so a phone photo lands far below this; the ceiling is
/// for the exceptions (a re-encoded PNG screenshot, a pasted lossless image).
const int agyMaxImageBytes = 5 * 1024 * 1024;

/// Decoded bytes all pictures of one prompt may hold together. One prompt is one JSON line on the
/// ACP pipe, and the whole line is held in memory while it is written.
const int agyMaxPromptBytes = 10 * 1024 * 1024;

/// What one prompt's pictures are accepted as. Kept in step with
/// `AgyImageContent.ALLOWED_MIME_TYPES` on the Kotlin side: the host is the authority (it is the
/// side that must not emit a block nobody validated), and this list is the same four types the
/// app's own sniffer can name.
const Set<String> agyImageMimeTypes = <String>{'image/png', 'image/jpeg', 'image/webp', 'image/gif'};

/// Sentences this feature needs. agy's own strings live in `agy_text.dart` (hard-coded Chinese, no
/// `l10n` keys): these are the same kind of copy for the same screen, and they name no model, no
/// provider and no file path.
abstract final class AgyAttachmentText {
  static const String addPictures = '添加图片';
  static const String pictures = '图片';

  /// The agent did not advertise `promptCapabilities.image`.
  static const String unsupported = '当前 agy 不支持图片输入（agent 未声明 image 能力），这里只能发文字。';

  /// Nothing is known yet: the host has no agent answer (agy is not running, or a build without
  /// the capability field). Offering a picker here would promise something unverified.
  static const String unknown = '还没确认 agy 是否支持图片：先启动 agy，再选图。';

  /// The host answered the question in a way this page cannot read.
  static const String checkFailed = '读取 agy 的图片能力失败，本次不发图片。';

  /// The system picker itself failed to hand back bytes (a revoked provider, a killed picker).
  static const String pickerFailed = '没能读取所选图片，本次没有添加。';

  static String notAnImage(String name) => '$name 不是图片：agy 这里只发图片。';
  static String empty(String name) => '$name 是空文件，没有内容可发。';
  static String tooLarge(String name) => '$name 超过 ${agyMaxImageBytes ~/ (1024 * 1024)} MB，请先裁小再发。';
  static String tooMany() => '一条消息最多 $agyMaxImages 张图片。';
  static String totalTooLarge() => '这些图片合计超过 ${agyMaxPromptBytes ~/ (1024 * 1024)} MB，请少选几张。';

  /// The transcript title of a turn that carried only pictures.
  static const String pictureOnlyTitle = '图片';
}

/// Whether agy's prompts may carry image blocks, as far as this page can tell.
enum AgyImageCapability {
  /// The host has not reported the agent's answer (no agent yet, or no such field).
  unknown,

  /// `agentCapabilities.promptCapabilities.image == true`.
  supported,

  /// The agent answered and did not claim image prompts.
  unsupported;

  /// Nothing may be offered or sent unless the agent said so.
  bool get canSend => this == AgyImageCapability.supported;
}

/// Reads the host's answer to "may this agent take pictures".
///
/// The field is `caps.promptImages`, derived from the agent's own `initialize` answer by the
/// Kotlin host (`AgyImageContent.readPromptImages`). An absent field is [AgyImageCapability.unknown]
/// and never a silent "no": the two mean different things to the person — "agy is not running yet"
/// versus "this agy cannot take pictures".
AgyImageCapability agyImageCapabilityOf(AgyJson caps) {
  final Object? value = caps['promptImages'];
  if (value is! bool) return AgyImageCapability.unknown;
  return value ? AgyImageCapability.supported : AgyImageCapability.unsupported;
}

/// How the capability question is asked. A test overrides this instead of standing up a channel.
typedef AgyCapsReader = Future<AgyJson> Function();

/// `caps` only: a question about the host, never a start, a session or a prompt.
Future<AgyJson> readAgyCapsFromChannel() => const AgyChannelTransport().call('caps');

final agyCapsReaderProvider = Provider<AgyCapsReader>((ref) => readAgyCapsFromChannel);

/// The live answer, asked at the moment a picker would open. Nothing is watched: this decides one
/// tap, it is not a piece of state the page draws.
final agyImageCapabilityProvider = FutureProvider<AgyImageCapability>((ref) async {
  try {
    return agyImageCapabilityOf(await ref.watch(agyCapsReaderProvider)());
  } catch (_) {
    // No host, no channel, a killed child: an unanswered question is not a permission.
    return AgyImageCapability.unknown;
  }
});

/// Why [a] cannot ride in an agy prompt next to [heldBytes] already in the tray, or null when it
/// can. Non-images are refused: agy's prompt here carries pictures and text, nothing else.
String? agyImageProblem(DraftAttachment a, {int heldBytes = 0}) {
  final String? mediaType = a.mediaType;
  if (mediaType == null || !agyImageMimeTypes.contains(mediaType)) {
    return AgyAttachmentText.notAnImage(a.name);
  }
  if (a.size == 0) return AgyAttachmentText.empty(a.name);
  if (a.size > agyMaxImageBytes) return AgyAttachmentText.tooLarge(a.name);
  if (heldBytes + a.size > agyMaxPromptBytes) return AgyAttachmentText.totalTooLarge();
  return null;
}

/// Bytes the tray holds, counted against [agyMaxPromptBytes].
int agyDraftBytes(Iterable<DraftAttachment> images) {
  int total = 0;
  for (final DraftAttachment image in images) {
    total += image.size;
  }
  return total;
}

/// One picture as ACP carries it: base64 data and its MIME type, nothing else.
///
/// The field names are the protocol's (`mimeType`, `data`), not this app's: the host reads this map
/// and writes the block verbatim.
@immutable
class AgyPromptImage {
  const AgyPromptImage({required this.mimeType, required this.data});

  /// Encodes [a] for the wire. Only callers that already passed [agyImageProblem] get here; a
  /// non-image would have no MIME type to send.
  factory AgyPromptImage.of(DraftAttachment a) {
    final String mimeType = a.mediaType ?? agyImageMimeTypes.first;
    return AgyPromptImage(mimeType: mimeType, data: base64Encode(a.bytes));
  }

  final String mimeType;

  /// Base64, no line breaks (ACP: "Base64-encoded image data").
  final String data;

  Map<String, Object?> toWire() => <String, Object?>{'mimeType': mimeType, 'data': data};
}

/// The `images` argument of the host's `prompt` call for one prompt.
List<Map<String, Object?>> agyPromptImages(Iterable<DraftAttachment> images) => <Map<String, Object?>>[
  for (final DraftAttachment image in images)
    if (image.mediaType != null && agyImageMimeTypes.contains(image.mediaType)) AgyPromptImage.of(image).toWire(),
];

/// The pictures picked but not sent yet.
///
/// Kept out of `AgyController` on purpose: a draft belongs to the composer, and the controller must
/// not learn about pictures that were never sent. The page reads this list when a send is
/// attempted and clears it only after the controller accepted the turn.
class AgyDraftImages extends Notifier<List<DraftAttachment>> {
  int _held = 0;

  @override
  List<DraftAttachment> build() => const <DraftAttachment>[];

  bool get isEmpty => state.isEmpty;
  bool get isNotEmpty => state.isNotEmpty;
  int get bytes => _held;

  /// Adds what the picker returned; returns the first reason anything was left out, or null.
  ///
  /// The whole batch is checked before any of it is kept: a selection that would not fit must not
  /// leave half of itself in the tray with no explanation.
  String? addAll(Iterable<DraftAttachment> picked) {
    final List<DraftAttachment> next = <DraftAttachment>[...state];
    int held = _held;
    String? problem;
    for (final DraftAttachment image in picked) {
      if (next.length >= agyMaxImages) {
        problem ??= AgyAttachmentText.tooMany();
        continue;
      }
      final String? issue = agyImageProblem(image, heldBytes: held);
      if (issue != null) {
        problem ??= issue;
        continue;
      }
      next.add(image);
      held += image.size;
    }
    if (next.length != state.length) {
      _held = held;
      state = List<DraftAttachment>.unmodifiable(next);
    }
    return problem;
  }

  void remove(DraftAttachment image) {
    if (!state.contains(image)) return;
    final int remaining = _held - image.size;
    _held = remaining < 0 ? 0 : remaining;
    state = List<DraftAttachment>.unmodifiable(state.where((DraftAttachment item) => item != image));
  }

  void clear() {
    _held = 0;
    state = const <DraftAttachment>[];
  }
}

final agyDraftImagesProvider = NotifierProvider<AgyDraftImages, List<DraftAttachment>>(AgyDraftImages.new);

/// Pictures of turns already sent, keyed by the transcript row's `seq`.
///
/// The agy transcript is built from ACP updates and carries attachment *metadata* only
/// (`UserChatItem.images` is an `ImageAttachment`, whose bytes the DSH chat fetches from a session
/// store agy does not have). These bytes are the page's own, so a sent row can still show what was
/// sent. They live as long as the page's session and no longer: nothing here is written to disk,
/// and a reopened conversation shows its text without pretending to have the pictures back.
class AgySentImages extends Notifier<Map<int, List<DraftAttachment>>> {
  /// Batches kept while they still fit in [maxBytes]; the oldest go first.
  static const int maxBytes = 48 * 1024 * 1024;

  @override
  Map<int, List<DraftAttachment>> build() => const <int, List<DraftAttachment>>{};

  List<DraftAttachment> of(int seq) => state[seq] ?? const <DraftAttachment>[];

  void remember(int seq, List<DraftAttachment> images) {
    if (images.isEmpty) return;
    final Map<int, List<DraftAttachment>> next = <int, List<DraftAttachment>>{
      ...state,
      seq: List<DraftAttachment>.unmodifiable(images),
    };
    // Oldest batches go first, and the batch being remembered never goes: a picture that is on
    // screen must not be evicted by the act of showing it.
    int total = 0;
    for (final List<DraftAttachment> batch in next.values) {
      total += agyDraftBytes(batch);
    }
    final List<int> oldestFirst = next.keys.toList()..sort();
    for (final int key in oldestFirst) {
      if (total <= maxBytes || key == seq) break;
      total -= agyDraftBytes(next[key]!);
      next.remove(key);
    }
    state = Map<int, List<DraftAttachment>>.unmodifiable(next);
  }

  void clear() => state = const <int, List<DraftAttachment>>{};
}

final agySentImagesProvider = NotifierProvider<AgySentImages, Map<int, List<DraftAttachment>>>(AgySentImages.new);
