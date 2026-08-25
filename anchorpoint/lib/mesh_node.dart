class MeshNode {
  final String id;
  final String remoteId; // The physical BLE address or UUID for connection
  final double distanceMeters;
  final double angleDegrees; // Radial angle on radar
  final bool isDirect; // Direct single-hop vs Multi-hop
  final int hops;
  final double latitude;
  final double longitude;
  final String? relayNodeId;
  final List<String> resources; // Resources offered by this node

  MeshNode({
    required this.id,
    required this.remoteId,
    required this.distanceMeters,
    required this.angleDegrees,
    required this.isDirect,
    required this.hops,
    required this.latitude,
    required this.longitude,
    this.relayNodeId,
    this.resources = const [],
  });
}