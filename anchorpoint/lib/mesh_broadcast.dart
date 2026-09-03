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

  /// Short line for lists; drops the raw `CATEGORY | n=2 | lat,lon` encoding.
  String get preview {
    final parsed = details;
    if (parsed.notes.isNotEmpty) return parsed.notes;
    return parsed.type;
  }

  /// Parsed triage fields from a `CATEGORY | n=2 | O2 | notes | lat,lon` payload.
  BroadcastDetails get details => BroadcastDetails.parse(content);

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

class BroadcastDetails {
  final String type;
  final int? headcount;
  final bool needsOxygen;
  final bool needsFormula;
  final String? location;
  final String notes;

  const BroadcastDetails({
    required this.type,
    required this.headcount,
    required this.needsOxygen,
    required this.needsFormula,
    required this.location,
    required this.notes,
  });

  factory BroadcastDetails.parse(String content) {
    final parts = content
        .split('|')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    String type = parts.isNotEmpty ? parts.first : 'GENERAL';
    int? headcount;
    var needsOxygen = false;
    var needsFormula = false;
    String? location;
    final notes = <String>[];
    for (var i = 1; i < parts.length; i++) {
      final part = parts[i];
      if (part.startsWith('n=')) {
        headcount = int.tryParse(part.substring(2));
      } else if (part == 'O2') {
        needsOxygen = true;
      } else if (part == 'FORMULA') {
        needsFormula = true;
      } else if (RegExp(r'^-?\d+\.\d+\s*,\s*-?\d+\.\d+$').hasMatch(part)) {
        location = part;
      } else {
        notes.add(part);
      }
    }
    if (parts.length == 1 && content.contains(':')) {
      final split = content.split(':');
      type = split.first.trim();
      notes.add(split.sublist(1).join(':').trim());
    }
    return BroadcastDetails(
      type: type,
      headcount: headcount,
      needsOxygen: needsOxygen,
      needsFormula: needsFormula,
      location: location,
      notes: notes.join(' | '),
    );
  }
}
