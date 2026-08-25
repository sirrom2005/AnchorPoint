import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'sos_triage_screen.dart';
import 'offer_help_screen.dart';
import 'network_settings_screen.dart';
import 'broadcast_logs_screen.dart';
import 'node_details_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'services/mesh_service.dart';
import 'services/storage_service.dart';
import 'services/telemetry_service.dart';
import 'services/service_locator.dart';
import 'map_screen.dart';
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
  bool _emergencyMode = false;
  TelemetryData? _telemetry;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
    _loadEmergencyMode();
    _startTelemetry();
  }

  void _startTelemetry() {
    sl<TelemetryService>().telemetryStream.listen((data) {
      if (mounted) {
        setState(() => _telemetry = data);
      }
    });
  }

  Future<void> _loadEmergencyMode() async {
    final mode = await sl<StorageService>().getEmergencyMode();
    if (mounted) {
      setState(() {
        _emergencyMode = mode;
        _radarController.duration = mode ? const Duration(seconds: 12) : const Duration(seconds: 4);
      });
      _radarController.repeat();
    }
  }

  @override
  void dispose() {
    _radarController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _emergencyMode ? Colors.black : const Color(0xFF0A0E14),
      body: SafeArea(
        child: Column(
          children: [
            _buildHeaderStatus(),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Consumer<MeshService>(
                    builder: (context, meshService, child) {
                      final nodes = meshService.currentNodes;
                      return AnimatedBuilder(
                        animation: _radarController,
                        builder: (context, child) {
                          return GestureDetector(
                            onTapUp: (details) {
                              final RenderBox box = context.findRenderObject() as RenderBox;
                              final center = Offset(box.size.width / 2, box.size.height / 2);
                              final maxRadius = math.min(box.size.width, box.size.height) * 0.42;

                              for (var node in nodes) {
                                final normalizedDist = (node.distanceMeters / 1200.0).clamp(0.1, 1.0);
                                final nodeRadius = normalizedDist * maxRadius;
                                final radians = (node.angleDegrees - 90) * (math.pi / 180);
                                final nodePos = Offset(
                                  center.dx + nodeRadius * math.cos(radians),
                                  center.dy + nodeRadius * math.sin(radians),
                                );

                                if ((details.localPosition - nodePos).distance < 20) {
                                  Navigator.push(context, MaterialPageRoute(builder: (context) => NodeDetailsScreen(node: node)));
                                  break;
                                }
                              }
                            },
                            child: CustomPaint(
                              size: Size.infinite,
                              painter: RadarPainter(
                                sweepAngle: _radarController.value * 2 * math.pi,
                                nodes: nodes,
                                isLowPower: _emergencyMode,
                              ),
                            ),
                          );
                        },
                      );
                    }
                  ),
                  Positioned(
                    top: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Consumer<MeshService>(
                        builder: (context, meshService, child) {
                          String label = 'CONNECTED: ${meshService.currentNodes.length} Nodes Nearby';
                          Color textColor = Colors.white70;
                          
                          if (meshService.status == MeshStatus.bluetoothOff) {
                            label = '⚠️ BLUETOOTH IS OFF';
                            textColor = Colors.orangeAccent;
                          } else if (meshService.status == MeshStatus.error) {
                            label = '❌ PERMISSIONS DENIED';
                            textColor = Colors.redAccent;
                          } else if (meshService.status == MeshStatus.initializing) {
                            label = 'INITIALIZING MESH...';
                          }

                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                label,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: textColor),
                              ),
                              if (meshService.status == MeshStatus.error)
                                Padding(
                                  padding: const EdgeInsets.only(left: 8.0),
                                  child: GestureDetector(
                                    onTap: () => openAppSettings(),
                                    child: const Text('OPEN SETTINGS', style: TextStyle(fontSize: 10, color: Colors.blue, decoration: TextDecoration.underline)),
                                  ),
                                ),
                            ],
                          );
                        }
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 16,
                    right: 16,
                    child: FloatingActionButton.small(
                      heroTag: 'map_btn',
                      backgroundColor: const Color(0xFF00E676),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const MapScreen())),
                      child: const Icon(Icons.map, color: Colors.black),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: _emergencyMode ? Colors.black : const Color(0xFF121820),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (context) => const NetworkSettingsScreen()));
                      _loadEmergencyMode();
                    },
                    child: _statusChip('BLE: ACTIVE', const Color(0xFF00E676))
                  ),
                  if (!_emergencyMode) ...[
                    const SizedBox(width: 8),
                    _statusChip('Wi-Fi: STANDBY', Colors.orangeAccent),
                  ],
                ],
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                (_telemetry?.batteryLevel ?? 0) > 20 ? Icons.battery_3_bar : Icons.battery_alert,
                color: (_telemetry?.batteryLevel ?? 0) > 20 ? Colors.greenAccent : Colors.redAccent,
                size: 16
              ),
              const SizedBox(width: 4),
              Text(
                '${(_telemetry?.batteryLevel ?? 92).toStringAsFixed(1)}%',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white70),
              ),
            ],
          ),
          IconButton(
            constraints: const BoxConstraints(),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const SearchScreen())),
            icon: const Icon(Icons.search, color: Colors.white70, size: 20),
          ),
          IconButton(
            constraints: const BoxConstraints(),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfileScreen())),
            icon: const Icon(Icons.person_outline, color: Colors.white70, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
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
      child: Consumer<MeshService>(
        builder: (context, meshService, child) {
          if (meshService.isSOSActive) {
            return ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00E676),
                foregroundColor: Colors.black,
                minimumSize: const Size(double.infinity, 54),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => meshService.resolveSOS(),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('MARK SOS AS RESOLVED', style: TextStyle(fontWeight: FontWeight.bold)),
            );
          }

          return Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFF3344),
                    foregroundColor: Colors.white,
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
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => const OfferHelpScreen()),
                    );
                  },
                  icon: const Icon(Icons.handshake_outlined, color: Colors.black),
                  label: const Text('OFFER HELP', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRecentBroadcastsDrawer() {
    return Consumer<MeshService>(
      builder: (context, meshService, child) {
        final broadcasts = meshService.getRecentBroadcasts();
        final now = DateTime.now();
        
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _emergencyMode ? Colors.black : const Color(0xFF121820),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            border: _emergencyMode ? const Border(top: BorderSide(color: Colors.white12)) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('RECENT LOCAL BROADCASTS (Within 500m)',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
                  TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const BroadcastLogsScreen())),
                    child: const Text('VIEW ALL', style: TextStyle(fontSize: 10, color: Color(0xFF00E676))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (broadcasts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No recent broadcasts detected.', style: TextStyle(fontSize: 12, color: Colors.grey)),
                )
              else
                ...broadcasts.take(2).map((b) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• ${DateFormat('h:mm a').format(b['timestamp'])} | ${b['nodeId']}: "${b['content']}"',
                    style: const TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                )),
            ],
          ),
        );
      },
    );
  }
}

class RadarPainter extends CustomPainter {
  final double sweepAngle;
  final List<MeshNode> nodes;
  final bool isLowPower;

  RadarPainter({required this.sweepAngle, required this.nodes, this.isLowPower = false});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) * 0.42;

    final gridPaint = Paint()
      ..color = Colors.cyan.withValues(alpha: isLowPower ? 0.05 : 0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(center, (maxRadius / 3) * i, gridPaint);
    }

    if (!isLowPower) {
      canvas.drawLine(Offset(center.dx - maxRadius, center.dy), Offset(center.dx + maxRadius, center.dy), gridPaint);
      canvas.drawLine(Offset(center.dx, center.dy - maxRadius), Offset(center.dx, center.dy + maxRadius), gridPaint);
    }

    final sweepPaint = Paint()
      ..shader = SweepGradient(
        center: Alignment.center,
        startAngle: 0.0,
        endAngle: math.pi * 2,
        colors: [
          Colors.cyan.withValues(alpha: 0.0),
          Colors.cyan.withValues(alpha: isLowPower ? 0.1 : 0.25),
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

      if (node.isDirect && !isLowPower) {
        canvas.drawLine(center, nodeOffset, Paint()..color = nodeColor.withValues(alpha: 0.3)..strokeWidth = 1.0);
      }

      canvas.drawCircle(nodeOffset, 5, Paint()..color = nodeColor);
    }
  }

  @override
  bool shouldRepaint(covariant RadarPainter oldDelegate) => true;
}