import 'package:matrix/matrix.dart';

extension SpaceDescendants on Room {
  Set<String> get descendantRoomIds {
    final result = <String>{};
    final queue = [this];
    while (queue.isNotEmpty) {
      for (final child in queue.removeLast().spaceChildren) {
        final id = child.roomId;
        if (id == null || id == this.id || !result.add(id)) continue;
        final room = client.getRoomById(RoomId(id));
        if (room != null && room.isSpace) queue.add(room);
      }
    }
    return result;
  }
}
