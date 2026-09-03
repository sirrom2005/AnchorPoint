class MeshNode {
  /// Display name advertised by the peer. Not unique and not trustworthy.
  final String id;

  /// Transport address used to open a GATT connection (BLE MAC on Android, an
  /// opaque per-device UUID on iOS).
  final String remoteId;

  /// The peer's stable mesh identity, learned from its identity characteristic
  /// or from a packet it sent. Null until we have talked to it.
  final String? stableId;

  final double distanceMeters;
  final int rssi;
  final double angleDegrees; // Radial angle on radar
  final bool isDirect; // Direct single-hop vs Multi-hop
  final int hops;
  final double latitude;
  final double longitude;
  final String? relayNodeId;
  final List<String> resources; // Resources offered by this node

  /// `ble` or `wifi`.
  final String transport;

  const MeshNode({
    required this.id,
    required this.remoteId,
    required this.distanceMeters,
    required this.angleDegrees,
    required this.isDirect,
    required this.hops,
    required this.latitude,
    required this.longitude,
    this.stableId,
    this.rssi = -100,
    this.relayNodeId,
    this.resources = const [],
    this.transport = 'ble',
  });

  MeshNode copyWith({
    String? id,
    String? stableId,
    double? distanceMeters,
    int? rssi,
    double? latitude,
    double? longitude,
    List<String>? resources,
    String? transport,
  }) {
    return MeshNode(
      id: id ?? this.id,
      remoteId: remoteId,
      stableId: stableId ?? this.stableId,
      distanceMeters: distanceMeters ?? this.distanceMeters,
      rssi: rssi ?? this.rssi,
      angleDegrees: angleDegrees,
      isDirect: isDirect,
      hops: hops,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      relayNodeId: relayNodeId,
      resources: resources ?? this.resources,
      transport: transport ?? this.transport,
    );
  }
}
