class MeshNode {
  final String id;
  final double distanceMeters;
  final double angleDegrees; // Radial angle on radar
  final bool isDirect; // Direct single-hop vs Multi-hop
  final int hops;

  MeshNode({
    required this.id,
    required this.distanceMeters,
    required this.angleDegrees,
    required this.isDirect,
    required this.hops,
  });
}