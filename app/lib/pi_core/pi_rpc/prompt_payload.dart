/// The `prompt` command's transport types, exactly as Pi 1.7 spells them.
///
/// Shapes come from the installed package's own docs
/// (`@earendil-works/pi-coding-agent` 1.7.0):
///
/// * `docs/rpc-commands.md` — `prompt` takes `message` plus an optional
///   `images` array, each entry an `ImageContent`:
///   `{"type":"image","data":"<base64>","mimeType":"image/png"}`;
/// * `docs/message-types.md` — `ImageContent.data` is base64 and `mimeType`
///   names the media type (`image/png`, `image/jpeg`, …).
///
/// There is no file field: a prompt carries text and images only. Everything
/// else a person attaches has to reach Pi another way (see
/// `pi_core/attachments/pi_attachment.dart`).
///
/// Pure Dart, no Flutter: the wire shape is testable without a device.
library;

import 'dart:convert';

/// Room a record needs besides its own fields: the `id` the client adds, the
/// `type`, and the LF. Small, fixed, and counted before a prompt is sent so the
/// native byte cap is never discovered as a refused write.
const int piRecordSlackBytes = 96;

/// One inline image (`ImageContent`).
class PiImageContent {
  const PiImageContent({required this.mimeType, required this.base64});

  /// `image/png`, `image/jpeg`, `image/gif`, `image/webp` — what Pi keeps
  /// inline. Anything else Pi tries to convert to PNG, or drops with a
  /// placeholder, so this client never sends one.
  final String mimeType;

  /// Standard base64 of the image bytes, no data-URI prefix.
  final String base64;

  /// The encoded image size in bytes, before base64 expansion.
  int get byteLength => (base64.length ~/ 4) * 3;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': 'image',
    'data': base64,
    'mimeType': mimeType,
  };
}

/// One `prompt` record: what Pi accepts, and what this client will write.
class PiPromptPayload {
  const PiPromptPayload({required this.message, this.images = const <PiImageContent>[]});

  final String message;
  final List<PiImageContent> images;

  bool get hasImages => images.isNotEmpty;

  /// The command fields (no `id`: the client adds that, and counts it).
  Map<String, dynamic> toFields() => <String, dynamic>{
    'message': message,
    if (images.isNotEmpty) 'images': <Map<String, dynamic>>[for (final PiImageContent image in images) image.toJson()],
  };

  /// The command as one JSON record, without the trailing LF.
  String encode() => jsonEncode(<String, dynamic>{'type': 'prompt', ...toFields()});

  /// UTF-8 bytes this record costs on the wire, including [piRecordSlackBytes].
  ///
  /// Measured by encoding, never estimated: the native side checks the real
  /// UTF-8 length against `PiWire.MAX_COMMAND_BYTES`, and base64 of CJK text
  /// (or of a large image) is exactly where an estimate would drift.
  int wireBytes() => utf8.encode(encode()).length + piRecordSlackBytes;
}
