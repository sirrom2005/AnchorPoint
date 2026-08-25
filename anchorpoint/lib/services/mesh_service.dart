import 'dart:async';
import '../mesh_node.dart';
import 'alert_service.dart';

class BroadcastMessage {
  final String nodeId;
  final String content;
  final DateTime timestamp;
  final double signalStrength;
  final bool isUrgent;

  BroadcastMessage({
    required this.nodeId,
    required this.content,
    required this.timestamp,
    required this.signalStrength,
    this.isUrgent = false,
  });
}

class VolunteerRequest {
  final String nodeId;
  final String type;
  final String distance;
  final String message;
  final String urgency;
  final DateTime timestamp;

  VolunteerRequest({
    required this.nodeId,
    required this.type,
    required this.distance,
    required this.message,
    required this.urgency,
    required this.timestamp,
  });
}

class MeshService {
  static final MeshService _instance = MeshService._internal();
  factory MeshService() => _instance;
  MeshService._internal();

  final AlertService _alertService = AlertService();

  static const double centerLat = 17.9712;
  static const double centerLon = -76.7928;

  final List<MeshNode> _nodes = [
    MeshNode(
      id: 'Node #01',
      distanceMeters: 100,
      angleDegrees: 45,
      isDirect: true,
      hops: 1,
      latitude: centerLat + 0.0006,
      longitude: centerLon + 0.0006,
      resources: ['WATER', 'TOOLS'],
    ),
    MeshNode(
      id: 'Node #02',
      distanceMeters: 350,
      angleDegrees: 120,
      isDirect: true,
      hops: 1,
      latitude: centerLat - 0.0015,
      longitude: centerLon + 0.0025,
      resources: ['FIRST AID', 'POWER'],
    ),
    MeshNode(
      id: 'Node #03',
      distanceMeters: 180,
      angleDegrees: 210,
      isDirect: true,
      hops: 1,
      latitude: centerLat - 0.0012,
      longitude: centerLon - 0.0008,
      resources: ['WATER', 'SHELTER'],
    ),
    MeshNode(
      id: 'Node #07',
      distanceMeters: 520,
      angleDegrees: 300,
      isDirect: false,
      hops: 2,
      latitude: centerLat + 0.0025,
      longitude: centerLon - 0.0040,
      relayNodeId: 'Node #02',
      resources: ['TOOLS'],
    ),
    MeshNode(
      id: 'Node #09',
      distanceMeters: 800,
      angleDegrees: 160,
      isDirect: false,
      hops: 2,
      latitude: centerLat - 0.0065,
      longitude: centerLon + 0.0025,
      relayNodeId: 'Node #03',
      resources: ['POWER'],
    ),
    MeshNode(
      id: 'Node #04',
      distanceMeters: 1100,
      angleDegrees: 15,
      isDirect: false,
      hops: 3,
      latitude: centerLat + 0.0090,
      longitude: centerLon + 0.0025,
      relayNodeId: 'Node #07',
      resources: ['FIRST AID'],
    ),
  ];

  Stream<List<MeshNode>> get nearbyNodesStream async* {
    yield _nodes;
  }

  List<MeshNode> get currentNodes => _nodes;

  List<BroadcastMessage> getRecentBroadcasts() {
    final now = DateTime.now();
    return [
      BroadcastMessage(
        nodeId: 'Node #01',
        content: 'Water distribution active at Sector 4.',
        timestamp: now.subtract(const Duration(minutes: 12)),
        signalStrength: -72,
      ),
      BroadcastMessage(
        nodeId: 'Node #03',
        content: 'Fallen tree blocking Pine St. Passage clear on foot.',
        timestamp: now.subtract(const Duration(minutes: 45)),
        signalStrength: -84,
        isUrgent: true,
      ),
    ];
  }

  List<VolunteerRequest> getActiveRequests() {
    final now = DateTime.now();
    return [
      VolunteerRequest(
        nodeId: 'Node #03',
        type: 'MEDICAL',
        distance: '180m',
        message: 'Requires insulin storage help. Power failing.',
        urgency: 'HIGH',
        timestamp: now.subtract(const Duration(minutes: 5)),
      ),
      VolunteerRequest(
        nodeId: 'Node #07',
        type: 'SHELTER',
        distance: '520m',
        message: '3 people needing temporary shelter from rain.',
        urgency: 'MEDIUM',
        timestamp: now.subtract(const Duration(minutes: 12)),
      ),
      VolunteerRequest(
        nodeId: 'Node #09',
        type: 'UTILITY',
        distance: '800m',
        message: 'Downed power line across driveway.',
        urgency: 'LOW',
        timestamp: now.subtract(const Duration(minutes: 25)),
      ),
    ];
  }

  List<MeshNode> searchResources(String query) {
    if (query.isEmpty) return [];
    return _nodes.where((node) {
      return node.resources.any((r) => r.contains(query.toUpperCase()));
    }).toList();
  }

  void simulateInboundSOS() {
    _alertService.triggerSOSAlert({
      'nodeId': 'Node #07',
      'category': 'MEDICAL',
      'distance': '520m',
      'message': 'SEVERE BLOOD LOSS - SECTOR 4 BRIDGE',
      'timestamp': DateTime.now().toIso8601String(),
    });
  }
}