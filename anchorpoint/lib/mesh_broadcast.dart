import 'services/mesh_engine.dart';

/// A one-to-many mesh message (an SOS or a resource offer).
///
/// Broadcasts used to be passed around as untyped maps whose `timestamp` was a
/// `DateTime` in memory but an ISO string once persisted, which crashed any
/// screen that read from the wrong source. Parsing happens here instead.
class MeshBroadcast {
  final String id;
  final String senderId;
  final String senderName;
  final String category;
  final String content;
  final DateTime timestamp;

  const MeshBroadcast({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.category,
    required this.content,
    required this.timestamp,
  });

  bool get isUrgent => category == 'SOS';

  String get label => isUrgent ? 'MESH SOS' : 'RESOURCE';

  factory MeshBroadcast.fromPacket(MeshPacket packet) {
    return MeshBroadcast(
      id: packet.id,
      senderId: packet.senderId,
      senderName: packet.senderName,
      category: packet.type,
      content: packet.payload,
      timestamp: DateTime.now(),
    );
  }

  /// Rebuilds a broadcast from the store-and-forward cache, falling back to the
  /// current time when a legacy record has no usable timestamp.
  static MeshBroadcast? fromStored(Map<String, dynamic> stored) {
    final type = stored['t'] as String?;
    if (type != 'SOS' && type != 'RESOURCE') return null;

    final senderId = (stored['s'] as String?) ?? 'unknown';
    return MeshBroadcast(
      id: (stored['id'] as String?) ?? senderId,
      senderId: senderId,
      senderName: (stored['sn'] as String?) ?? senderId,
      category: type!,
      content: (stored['p'] as String?) ?? '',
      timestamp: DateTime.tryParse(stored['stored_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
