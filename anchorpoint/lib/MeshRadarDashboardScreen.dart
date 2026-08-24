import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'SOSTriageScreen.dart';
import 'mesh_node.dart';

class MeshRadarDashboardScreen extends StatefulWidget {
  const MeshRadarDashboardScreen({super.key});

  @override
  State<MeshRadarDashboardScreen> createState() =>
      _MeshRadarDashboardScreenState();
}

class _MeshRadarDashboardScreenState extends State<MeshRadarDashboardScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _radarController;

  final List<MeshNode> _nodes = [
    MeshNode(id: 'Node #01', distanceMeters: 100, angleDegrees: 45, isDirect: true, hops: 1),
    MeshNode(id: 'Node #02', distanceMeters: 350, angleDegrees: 120, isDirect: true, hops: 1),
    MeshNode(id: 'Node #03', distanceMeters: 180, angleDegrees: 210, isDirect: true, hops: 1),
    MeshNode(id: 'Node #07', distanceMeters: 520, angleDegrees: 300, isDirect: false, hops: 2),
    MeshNode(id: 'Node #09', distanceMeters: 800, angleDegrees: 160, isDirect: false, hops: 2),
    MeshNode(id: 'Node #04', distanceMeters: 1100, angleDegrees: 15, isDirect: false, hops: 3),
  ];

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
  }

  @override
  void dispose() {
    _radarController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildHeaderStatus(),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _radarController,
                    builder: (context, child) {
                      return CustomPaint(
                        size: Size.infinite,
                        painter: RadarPainter(
                          sweepAngle: _radarController.value * 2 * math.pi,
                          nodes: _nodes,
                        ),
                      );
                    },
                  ),
                  Positioned(
                    top: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Text(
                        'CONNECTED: ${_nodes.length} Nodes Nearby (100m - 1.2km)',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white70),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _buildActionButtons(context),
            _buildRecentBroadcastsDrawer(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderStatus() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: const Color(0xFF121820),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              _statusChip('BLE: ACTIVE', const Color(0xFF00E676)),
              const SizedBox(width: 8),
              _statusChip('Wi-Fi: STANDBY', Colors.orangeAccent),
            ],
          ),
          const Row(
            children: [
              Icon(Icons.battery_3_bar, color: Colors.greenAccent, size: 18),
              SizedBox(width: 4),
              Text(
                '92% (-2.1%/hr)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        border: Border.all(color: color, width: 1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        children: [
          Expanded(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF3344),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SOSTriageScreen()),
                );
              },
              icon: const Icon(Icons.warning_amber_rounded, color: Colors.white),
              label: const Text('BROADCAST SOS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00E676),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {},
              icon: const Icon(Icons.handshake_outlined, color: Colors.black),
              label: const Text('OFFER HELP', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentBroadcastsDrawer() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: Color(0xFF121820),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('RECENT LOCAL BROADCASTS (Within 500m)',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
          SizedBox(height: 8),
          Text('• 12m ago | Node #01: "Water distribution active at Sector 4."',
              style: TextStyle(fontSize: 13, color: Colors.white70)),
          SizedBox(height: 4),
          Text('• 45m ago | Node #03: "Fallen tree blocking Pine St. Passage clear on foot."',
              style: TextStyle(fontSize: 13, color: Colors.white70)),
        ],
      ),
    );
  }
}

class RadarPainter extends CustomPainter {
  final double sweepAngle;
  final List<MeshNode> nodes;

  RadarPainter({required this.sweepAngle, required this.nodes});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) * 0.42;

    final gridPaint = Paint()
      ..color = Colors.cyan.withOpacity(0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(center, (maxRadius / 3) * i, gridPaint);
    }

    canvas.drawLine(Offset(center.dx - maxRadius, center.dy), Offset(center.dx + maxRadius, center.dy), gridPaint);
    canvas.drawLine(Offset(center.dx, center.dy - maxRadius), Offset(center.dx, center.dy + maxRadius), gridPaint);

    final sweepPaint = Paint()
      ..shader = SweepGradient(
        center: Alignment.center,
        startAngle: 0.0,
        endAngle: math.pi * 2,
        colors: [
          Colors.cyan.withOpacity(0.0),
          Colors.cyan.withOpacity(0.25),
        ],
        stops: const [0.75, 1.0],
        transform: GradientRotation(sweepAngle),
      ).createShader(Rect.fromCircle(center: center, radius: maxRadius));

    canvas.drawCircle(center, maxRadius, sweepPaint);
    canvas.drawCircle(center, 6, Paint()..color = Colors.white);

    for (var node in nodes) {
      final normalizedDist = (node.distanceMeters / 1200.0).clamp(0.1, 1.0);
      final nodeRadius = normalizedDist * maxRadius;
      final radians = (node.angleDegrees - 90) * (math.pi / 180);

      final nodeX = center.dx + nodeRadius * math.cos(radians);
      final nodeY = center.dy + nodeRadius * math.sin(radians);
      final nodeOffset = Offset(nodeX, nodeY);

      final nodeColor = node.isDirect ? const Color(0xFF00E676) : Colors.orangeAccent;

      if (node.isDirect) {
        canvas.drawLine(center, nodeOffset, Paint()..color = nodeColor.withOpacity(0.3)..strokeWidth = 1.0);
      }

      canvas.drawCircle(nodeOffset, 5, Paint()..color = nodeColor);
    }
  }

  @override
  bool shouldRepaint(covariant RadarPainter oldDelegate) => true;
}