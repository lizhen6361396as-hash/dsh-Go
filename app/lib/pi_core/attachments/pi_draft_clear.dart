/// What a finished send may clear, decided without a widget tree.
///
/// The composer's send is async: it awaits the controller, which awaits staging,
/// which awaits the platform. In that window the person can switch conversation,
/// master or engine, type more, or pick another file. So the send takes a
/// snapshot first and this function answers the only safe question afterwards:
///
/// * **same slot** — the composer still shows the conversation the message came
///   from: clear the submitted text only if it was not edited, and remove only
///   the attachments that were submitted;
/// * **other slot** — leave the composer alone entirely (it belongs to another
///   conversation now) and let the caller correct the stored draft of the old
///   slot instead.
///
/// Pure Dart on purpose: the decision is the part that can be wrong, so it is
/// testable without a device or a widget.
library;

/// The composer state a send must not touch after the fact.
class PiDraftClear {
  const PiDraftClear({
    required this.sameSlot,
    required this.clearText,
    required this.removeAttachmentIds,
  });

  /// The composer still shows the slot the message was sent from.
  final bool sameSlot;

  /// The text may be cleared: it is the submitted text, unchanged.
  final bool clearText;

  /// Only these attachments leave the tray — anything picked meanwhile stays.
  final Set<int> removeAttachmentIds;
}

/// [submitted] is the snapshot taken before the send; [current] is what the
/// composer holds now.
PiDraftClear piDraftClear({
  required String submittedKey,
  required String submittedText,
  required Set<int> submittedAttachmentIds,
  required String currentKey,
  required String currentText,
}) {
  final bool sameSlot = submittedKey == currentKey;
  if (!sameSlot) {
    // Another conversation (or a rebuilt draft scope) owns the composer: nothing
    // here may be cleared, and the caller fixes the stored draft by key instead.
    return const PiDraftClear(sameSlot: false, clearText: false, removeAttachmentIds: <int>{});
  }
  return PiDraftClear(
    sameSlot: true,
    clearText: currentText.trim() == submittedText.trim(),
    removeAttachmentIds: submittedAttachmentIds,
  );
}
