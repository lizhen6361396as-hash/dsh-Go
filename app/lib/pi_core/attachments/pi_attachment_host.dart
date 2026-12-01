/// The one platform capability the attachment codec needs.
///
/// Kept as an interface in `pi_core` so the whole path — plan, stage, prompt —
/// is testable without Flutter or a phone: a test supplies an in-memory host,
/// the app supplies [NativePiAttachments] over the `dsh/pi` channel.
///
/// Nothing here reads the phone's storage. [stage] receives the bytes the person
/// picked and answers the guest path they were written to; [limits] is the
/// bridge's own answer about what one record and one file may hold.
library;

import '../pi_rpc/prompt_payload.dart';
import 'pi_attachment.dart';

/// Where one staged attachment landed.
class PiAttachmentStage {
  const PiAttachmentStage({
    required this.name,
    required this.guestPath,
    required this.bytes,
    this.scope = '',
    this.request = '',
  });

  /// The name the bridge actually used (it may add `-2` to avoid a clash).
  final String name;

  /// Guest-absolute path, e.g. `/root/pi-inbox/local-pi-1/req-17…-1/notes.txt`.
  final String guestPath;

  final int bytes;

  /// The conversation and request the file was written under, as the bridge
  /// normalised them. Empty for a stage answer from an older build.
  final String scope;
  final String request;

  /// The file name inside [guestPath], which is the only name the prompt may
  /// name: it is the one the bridge sanitised.
  String get safeName {
    final int slash = guestPath.lastIndexOf('/');
    return slash >= 0 && slash < guestPath.length - 1 ? guestPath.substring(slash + 1) : name;
  }

  @override
  String toString() => 'PiAttachmentStage($name, $guestPath, $bytes B)';
}

/// Staging and limits, as the native bridge answers them.
abstract class PiAttachmentHost {
  /// The live numbers, cached by the implementation. Throws when the bridge
  /// cannot be asked, which is a real state: the caller then sends text only.
  Future<PiAttachmentLimits> limits();

  /// Writes the picked bytes into the guest's inbox and answers the path.
  ///
  /// [scope] is the conversation and [request] the prompt inside it: the native
  /// side writes to `pi-inbox/<scope>/<request>/`, so one conversation can never
  /// overwrite or prune another's files, and a live run keeps its own.
  /// Throws when the native side refuses (rootfs missing, write failed).
  /// [activeRequests] are prompts Pi has not settled yet: their files must
  /// survive this stage, even when they are older than the newest ones.
  Future<PiAttachmentStage> stage(
    PiAttachment attachment, {
    required String scope,
    required String request,
    List<String> activeRequests = const <String>[],
  });

  /// Empties one conversation's staging directory. Best effort, and scoped on
  /// purpose: a different conversation's run may still be reading its files.
  Future<void> clear(String scope);
}

/// Removes the staged files of exactly one conversation, without a Pi process.
///
/// A [PiAttachmentHost] only exists while a session does, so a conversation
/// forgotten after a crash or while Pi is closed would keep its files forever.
/// This seam answers the same question at the channel level: one validated
/// scope in, only `<inbox>/<scope>/` deleted, never a whole-inbox call (the
/// native side has none on purpose — see `PiStdioProtocol.version`).
typedef PiAttachmentCleaner = Future<void> Function(String scope);

/// The payload of one prompt that carries attachments, plus what it refused.
class PiAttachedPrompt {
  const PiAttachedPrompt({required this.payload, required this.problems, required this.sentNames});

  final PiPromptPayload payload;
  final List<PiAttachmentProblem> problems;

  /// Names that really went out, for the transcript echo.
  final List<String> sentNames;
}
