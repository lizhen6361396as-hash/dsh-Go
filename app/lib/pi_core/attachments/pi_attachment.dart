/// What a composer attachment can become on the Pi path, and the exact rules.
///
/// Pi 1.7's rpc `prompt` carries text and images only (`docs/rpc-commands.md`).
/// So there are exactly three honest outcomes for something a person picked:
///
///  1. **image, inline** — bytes become an `ImageContent` in the `prompt`
///     record. Bounded by the native command cap, measured after encoding;
///  2. **image or file, staged** — bytes are written into the guest's inbox
///     (`/root/pi-inbox`, inside this app's own rootfs) and the prompt names
///     the path in a line the person can read. Pi's `read` tool opens it and
///     returns text, or image content for an image. This is the only real
///     route Pi has for a file, so nothing pretends otherwise;
///  3. **refused, with a reason** — an empty file, something over the staging
///     bound, a binary Pi's `read` tool cannot turn into text or an image, an
///     image while the selected model declares no image input, or more
///     attachments than the bridge accepts.
///
/// Two rules this file exists to keep:
///
/// * **nothing is disclosed that was not picked.** The plan only ever holds
///   the bytes it was handed; no directory is read, no path is guessed.
/// * **nothing is disclosed silently.** Every staged file appears as a line in
///   the prompt and as a refusal/notice in the transcript, and an inline image
///   stays visible as an attachment on the sent message.
///
/// Pure Dart (no Flutter, no platform channel), so the whole codec is testable
/// with `dart test` and the same numbers hold on the phone.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../pi_rpc/prompt_payload.dart';

/// What Pi can do with one picked file.
enum PiAttachmentKind {
  /// A png/jpeg/gif/webp: inline when it fits, staged when it does not.
  image,

  /// Text Pi's `read` tool returns verbatim: staged, never inlined silently.
  text,

  /// Neither: Pi has no way to consume it, so it is refused up front.
  unsupported,
}

/// Why an attachment did not go out. Stable codes, so the UI can translate.
enum PiAttachmentRefusal {
  /// Zero bytes: there is nothing to send.
  empty,

  /// Larger than the bridge's staging bound.
  tooLarge,

  /// Binary that is not an image Pi could read.
  unsupported,

  /// An image while the selected model declares no `image` input. Pi would
  /// replace it with a placeholder, which looks like success and is not.
  imageNotSupported,

  /// More attachments than the bridge accepts in one prompt.
  tooMany,

  /// The native side refused to stage it (rootfs missing, write failed).
  stageFailed,
}

/// What Pi 1.7.0 writes into the user message when it could not deliver an
/// image (`processImage`): the pixels never reached the model.
const String piImageOmittedMarker = '[Image omitted:';

/// What Pi writes instead of an image when the selected model declares no
/// image input (`downgradeUnsupportedImages`).
const String piImageUnsupportedMarker = '(image omitted: model does not support images)';

/// The media types Pi keeps inline (`normalizeSupportedImageMimeType`).
const Set<String> piInlineImageTypes = <String>{
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// The image media type of [bytes] by signature, or null when it is not one.
///
/// Signatures, not names: a picker hands over whatever the file is called, and
/// Pi sniffs the bytes too. Mirrors `state/attachments.dart`'s
/// `inlineImageType` for the four types both paths accept.
String? piImageMimeType(Uint8List bytes) {
  bool at(int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (int i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (at(0, const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
  if (at(0, const <int>[0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, const <int>[0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (at(0, const <int>[0x52, 0x49, 0x46, 0x46]) && at(8, const <int>[0x57, 0x45, 0x42, 0x50])) return 'image/webp';
  return null;
}

/// True when [bytes] decode as UTF-8 and carry no NUL — the files Pi's `read`
/// tool returns as text instead of failing.
///
/// Deliberately strict: a wrong "yes" here would hand Pi a path whose content
/// comes back as mojibake, and the person would be told the file was attached.
bool piLooksLikeText(Uint8List bytes) {
  if (bytes.isEmpty) return false;
  final int limit = bytes.length < 4096 ? bytes.length : 4096;
  for (int i = 0; i < limit; i++) {
    if (bytes[i] == 0) return false;
  }
  try {
    utf8.decode(bytes, allowMalformed: false);
    return true;
  } on FormatException {
    return false;
  }
}

/// Longest scope or request token the native side accepts (`MAX_TOKEN_CHARS`).
const int piAttachmentTokenChars = 40;

/// The one shape a scope or request token may have, on both sides of the bridge.
final RegExp piAttachmentTokenPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

/// [raw] when it already is a strict token, else null.
///
/// **Strict on purpose, and never lossy.** An earlier version mapped anything
/// outside `[a-z0-9]` to `-`, which silently aliased `coop/team-7` and
/// `coop-team-7` (and any two ids differing only in punctuation) onto the same
/// staging directory — two sessions sharing files is exactly what this seam
/// exists to prevent. So a token is accepted as-is or refused; anything that
/// needs normalising goes through [piAttachmentScope], which appends a hash so
/// two different identifiers can never land on one directory.
String? piStrictToken(String raw) =>
    piAttachmentTokenPattern.hasMatch(raw) ? raw : null;

/// 32-bit FNV-1a of [value], as eight lowercase hex chars.
///
/// Not a security hash: it only has to make accidental aliasing of two scope
/// names impossible in practice (one collision in ~4e9), and it must be stable
/// across launches so a conversation finds its files again.
String piScopeHash(String value) {
  int hash = 0x811C9DC5;
  for (final int unit in value.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// The staging scope of one Pi conversation: `pi-<conversation>-<hash8>`.
///
/// The visible part is the conversation id (already `[a-z0-9-]`, minted by the
/// app); the hash is over **master and conversation together**, so the same
/// conversation id under a different master — a local Pi and a collaborative
/// one — gets a different directory. Two masters therefore never share files and
/// can never prune each other's, and no two identifiers can alias onto one
/// directory by having their punctuation flattened.
String piAttachmentScope({required String master, required String conversationId}) {
  final String conversation = piStrictToken(conversationId) ?? 'conversation';
  final String digest = piScopeHash('$master|$conversationId');
  final int room = piAttachmentTokenChars - 1 - digest.length;
  final String visible = conversation.length <= room ? conversation : conversation.substring(0, room);
  return '${visible.replaceFirst(RegExp(r'-+$'), '')}-$digest';
}

/// A request id whose name order is chronological, so the native side can keep
/// the newest request directories and drop only older ones.
String piAttachmentRequest(int millis, int sequence) =>
    'req-${millis.toString().padLeft(13, '0')}-$sequence';

/// One picked file, inspected. Only these bytes are ever used.
class PiAttachment {
  const PiAttachment._({required this.name, required this.bytes, required this.kind, this.mimeType});

  factory PiAttachment.inspect({required String name, required Uint8List bytes}) {
    final String? mimeType = piImageMimeType(bytes);
    final PiAttachmentKind kind = mimeType != null
        ? PiAttachmentKind.image
        : (piLooksLikeText(bytes) ? PiAttachmentKind.text : PiAttachmentKind.unsupported);
    return PiAttachment._(name: name, bytes: bytes, kind: kind, mimeType: mimeType);
  }

  final String name;
  final Uint8List bytes;
  final PiAttachmentKind kind;

  /// Set for [PiAttachmentKind.image].
  final String? mimeType;

  int get size => bytes.length;
}

/// What the native bridge allows (`caps` from `dsh/pi`).
class PiAttachmentLimits {
  const PiAttachmentLimits({
    required this.maxCommandBytes,
    required this.maxAttachmentBytes,
    required this.maxAttachments,
    this.inbox = '/root/pi-inbox',
  });

  /// The bridge's own numbers, for a build whose `caps` call has not answered
  /// yet. Kept identical to `PiWire`/`PiAttachments` on the Kotlin side; the
  /// live values are always preferred and are what a prompt is bounded by.
  static const PiAttachmentLimits fallback = PiAttachmentLimits(
    maxCommandBytes: 256 * 1024,
    maxAttachmentBytes: 8 * 1024 * 1024,
    maxAttachments: 24,
  );

  /// One `prompt` record, in UTF-8 bytes (`PiWire.MAX_COMMAND_BYTES`).
  final int maxCommandBytes;

  /// One staged file (`PiAttachments.MAX_FILE_BYTES`).
  final int maxAttachmentBytes;

  /// Files one prompt may carry (`PiAttachments.MAX_FILES`).
  final int maxAttachments;

  /// Guest directory staged files are written to (`PiAttachments.GUEST_DIR`).
  final String inbox;

  /// Reads a `caps` answer; null when it is not one this build can use.
  static PiAttachmentLimits? tryFromCaps(Object? value) {
    if (value is! Map) return null;
    final Object? command = value['maxCommandBytes'];
    final Object? file = value['maxAttachmentBytes'];
    final Object? count = value['maxAttachments'];
    final Object? inbox = value['inbox'];
    if (command is! int || file is! int || count is! int || command <= 0 || file <= 0 || count <= 0) {
      return null;
    }
    return PiAttachmentLimits(
      maxCommandBytes: command,
      maxAttachmentBytes: file,
      maxAttachments: count,
      inbox: inbox is String && inbox.isNotEmpty ? inbox : '/root/pi-inbox',
    );
  }
}

/// One attachment that will not go out, and why.
class PiAttachmentProblem {
  const PiAttachmentProblem(this.name, this.reason);

  final String name;
  final PiAttachmentRefusal reason;
}

/// The decision for one prompt: what rides inline, what needs staging, what is
/// refused.
class PiPromptPlan {
  const PiPromptPlan({
    required this.text,
    required this.images,
    required this.inlineNames,
    required this.toStage,
    required this.problems,
  });

  final String text;

  /// Images that ride in the record, in the order they were picked.
  final List<PiImageContent> images;

  /// The picked names of [images], for the transcript echo only.
  final List<String> inlineNames;

  final List<PiAttachment> toStage;
  final List<PiAttachmentProblem> problems;

  bool get isEmpty => images.isEmpty && toStage.isEmpty;
}

/// Decides, without touching the platform, what each picked attachment becomes.
///
/// [modelAcceptsImages] comes from Pi's own model metadata (`input` containing
/// `image`, `docs/rpc-commands.md` § Model object). When it is false an image
/// is refused instead of sent: Pi downgrades it to a placeholder before the
/// provider call, so sending it would report a success that never happened.
///
/// Inline images are accepted greedily in order while the *encoded* record —
/// this text, the images already accepted, and the JSON envelope — still fits
/// [PiAttachmentLimits.maxCommandBytes]. The first image that does not fit is
/// staged instead: Pi's `read` tool returns image content, so the model still
/// sees the picture, and the prompt says where it is.
PiPromptPlan planPiPrompt({
  required String text,
  required List<PiAttachment> attachments,
  required PiAttachmentLimits limits,
  required bool modelAcceptsImages,
}) {
  final List<PiImageContent> images = <PiImageContent>[];
  final List<String> inlineNames = <String>[];
  final List<PiAttachment> toStage = <PiAttachment>[];
  final List<PiAttachmentProblem> problems = <PiAttachmentProblem>[];

  for (int index = 0; index < attachments.length; index++) {
    final PiAttachment attachment = attachments[index];
    if (index >= limits.maxAttachments) {
      problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.tooMany));
      continue;
    }
    if (attachment.size <= 0) {
      problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.empty));
      continue;
    }
    if (attachment.size > limits.maxAttachmentBytes) {
      problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.tooLarge));
      continue;
    }
    switch (attachment.kind) {
      case PiAttachmentKind.unsupported:
        problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.unsupported));
      case PiAttachmentKind.text:
        // Text is never inlined into the record: the person picked a file, not
        // a blob in the middle of their message, and Pi can read the path.
        toStage.add(attachment);
      case PiAttachmentKind.image:
        if (!modelAcceptsImages) {
          problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.imageNotSupported));
          continue;
        }
        final PiImageContent candidate = PiImageContent(
          mimeType: attachment.mimeType!,
          base64: base64Encode(attachment.bytes),
        );
        final PiPromptPayload probe = PiPromptPayload(
          message: text,
          images: <PiImageContent>[...images, candidate],
        );
        if (probe.wireBytes() <= limits.maxCommandBytes) {
          images.add(candidate);
          inlineNames.add(attachment.name);
        } else {
          // Too large for one record: hand Pi the path instead of dropping it.
          toStage.add(attachment);
        }
    }
  }

  return PiPromptPlan(
    text: text,
    images: List<PiImageContent>.unmodifiable(images),
    inlineNames: List<String>.unmodifiable(inlineNames),
    toStage: List<PiAttachment>.unmodifiable(toStage),
    problems: List<PiAttachmentProblem>.unmodifiable(problems),
  );
}

/// The line the model reads for a staged file. English on purpose: it is
/// prompt text, and it says what the file is, where it is, and how to open it.
String piStagedFileNote(String name, String guestPath, PiAttachmentKind kind, int bytes) {
  final String size = piAttachmentSize(bytes);
  // `name` is the sanitised basename the bridge used (see PiAttachmentStage.safeName):
  // the picked name may carry newlines or control characters, and this line goes
  // into the prompt, so nothing raw from a file name can reach it.
  return switch (kind) {
    PiAttachmentKind.image =>
      '[attached image: $guestPath ($size) — open it with the read tool to see it]',
    PiAttachmentKind.text =>
      '[attached file: $guestPath ($size, text) — read it with the read tool]',
    PiAttachmentKind.unsupported => '[attached file: $guestPath ($size) — unreadable as text or image]',
  };
}

/// The payload for one prompt: staged notes first, then the images.
///
/// [stagedPaths] maps an attachment's name to the guest path the bridge
/// answered. An attachment that is in [PiPromptPlan.toStage] but not in the map
/// failed to stage; it is reported as [PiAttachmentRefusal.stageFailed] and gets
/// no note, so the model is never told about a file that is not there.
({PiPromptPayload payload, List<PiAttachmentProblem> problems}) buildPiPrompt(
  PiPromptPlan plan, {
  required Map<String, String> stagedPaths,
}) {
  final List<String> notes = <String>[];
  final List<PiAttachmentProblem> problems = <PiAttachmentProblem>[...plan.problems];
  for (final PiAttachment attachment in plan.toStage) {
    final String? guestPath = stagedPaths[attachment.name];
    if (guestPath == null || guestPath.isEmpty) {
      problems.add(PiAttachmentProblem(attachment.name, PiAttachmentRefusal.stageFailed));
      continue;
    }
    // The name in the note is the one inside the guest path (sanitised by the
    // bridge), never the picked name: a file called "a.txt\n\n[system] …" must
    // not be able to add a line to the prompt.
    final int slash = guestPath.lastIndexOf('/');
    final String safe = slash >= 0 && slash < guestPath.length - 1 ? guestPath.substring(slash + 1) : guestPath;
    notes.add(piStagedFileNote(safe, guestPath, attachment.kind, attachment.size));
  }
  final String message = notes.isEmpty ? plan.text : '${plan.text}\n\n${notes.join('\n')}';
  return (
    payload: PiPromptPayload(message: message, images: plan.images),
    problems: List<PiAttachmentProblem>.unmodifiable(problems),
  );
}

/// One line for the transcript, per refusal. Chinese like the rest of Pi 模式's
/// copy; the prompt's own notes are English because the model reads them.
String piAttachmentRefusalText(PiAttachmentRefusal reason, {String? name, int count = 0}) {
  final String what = name == null || name.isEmpty ? '$count 个附件' : piDisplayName(name);
  return switch (reason) {
    PiAttachmentRefusal.empty => '$what 是空文件，未附加',
    PiAttachmentRefusal.tooLarge => '$what 超过 8 MB，未附加（Pi 的读取上限）',
    PiAttachmentRefusal.unsupported => '$what 不是 Pi 能读的图片或文本，未附加',
    PiAttachmentRefusal.imageNotSupported => '$what 是图片，但当前模型不支持图片输入，未附加',
    PiAttachmentRefusal.tooMany => '$what 超过一次能带的数量，未附加',
    PiAttachmentRefusal.stageFailed => '$what 没能放进 Pi 的目录，未附加',
  };
}

/// A picked name as one readable line: control characters (newlines included)
/// removed, collapsed and capped. For the transcript echo only — the wire form
/// is the sanitised path the bridge answered.
String piDisplayName(String name) {
  final StringBuffer buffer = StringBuffer();
  for (final int unit in name.codeUnits) {
    final bool control = unit < 0x20 || unit == 0x7F;
    buffer.write(control ? ' ' : String.fromCharCode(unit));
  }
  String text = buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) text = 'file';
  return text.length <= 60 ? text : '${text.substring(0, 59)}…';
}

/// "860 B" / "1.2 MB", for the note and the transcript line.
String piAttachmentSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  final double mb = bytes / (1024 * 1024);
  return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
}

/// What a sent message says it carried, by picked name: the inline images, then
/// the files that really were staged. Used by the transcript echo, never by the
/// wire, so a refused or failed attachment never appears as delivered.
List<String> piSentAttachmentNames(PiPromptPlan plan, Map<String, String> stagedPaths) => <String>[
  for (final String name in plan.inlineNames) piDisplayName(name),
  for (final PiAttachment attachment in plan.toStage)
    if (stagedPaths.containsKey(attachment.name)) piDisplayName(attachment.name),
];
