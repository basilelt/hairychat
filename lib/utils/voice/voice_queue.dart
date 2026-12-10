// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

enum VoiceQueueKind { voice, other, ignored }

class VoiceQueueItem {
  final String id;
  final VoiceQueueKind kind;
  final bool isOwn;

  const VoiceQueueItem(this.id, this.kind, {this.isOwn = false});
}

/// [oldestFirst] is the room history in chronological order. Returns the id
/// of the voice message that directly follows [currentId], or null when
/// the next visible message is not a voice message (or is already played).
String? nextVoiceId(
  List<VoiceQueueItem> oldestFirst,
  String currentId, {
  required bool Function(String id) isPlayed,
  bool requireUnplayed = true,
}) {
  final start = oldestFirst.indexWhere((e) => e.id == currentId);
  if (start < 0) return null;
  for (var i = start + 1; i < oldestFirst.length; i++) {
    final item = oldestFirst[i];
    if (item.kind == VoiceQueueKind.ignored) continue;
    if (item.kind != VoiceQueueKind.voice) return null;
    if (requireUnplayed && (item.isOwn || isPlayed(item.id))) return null;
    return item.id;
  }
  return null;
}
