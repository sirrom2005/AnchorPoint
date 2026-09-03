import 'dart:async';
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
  State<MeshRadarDashboardScreen> createState() => _MeshRadarDashboardScreenState();
}

class _MeshRadarDashboardScreenState extends State<MeshRadarDashboardScreen>
    with SingleTickerProviderStateMixin {
  static const double _radarRangeMeters = 1200.0;

  late AnimationController _radarController;
  StreamSubscription<TelemetryData>? _telemetrySubscription;

  bool _emergencyMode = false;
  TelemetryData? _telemetry;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();

    _telemetry = sl<TelemetryService>().latest;
    _telemetrySubscription = sl<TelemetryService>().telemetryStream.listen((data) {
      if (mounted) setState(() => _telemetry = data);
    });

    _loadEmergencyMode();
  }

  @override
  void dispose() {
    _telemetrySubscription?.cancel();
    _radarController.dispose();
    super.dispose();
  }

  Future<void> _loadEmergencyMode() async {
    final mode = await sl<StorageService>().getEmergencyMode();
    if (!mounted) return;

    setState(() => _emergencyMode = mode);

    // Changing duration mid-flight requires restarting the repeat cycle.
    _radarController
      ..stop()
      ..duration = mode ? const Duration(seconds: 12) : const Duration(seconds: 4)
      ..repeat();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _emergencyMode ? Colors.black : const Color(0xFF0A0E14),
      body: SafeArea(
        child: Column(
          children: [
            _buildHeaderStatus(),
            Expanded(child: _buildRadar()),
            _buildActionButtons(context),
            _buildRecentBroadcastsDrawer(),
          ],
        ),
      ),
    );
  }

  Widget _buildRadar() {
    return Stack(
      alignment: Alignment.center,
      children: [
        Consumer<MeshService>(
          builder: (context, meshService, child) {
            final nodes = meshService.currentNodes;

            return LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);

                return AnimatedBuilder(
                  animation: _radarController,
                  builder: (context, child) {
                    return GestureDetector(
                      onTapUp: (details) =>
                          _handleRadarTap(details.localPosition, size, nodes),
                      child: CustomPaint(
                        size: size,
                        painter: RadarPainter(
                          sweepAngle: _radarController.value * 2 * math.pi,
                          nodes: nodes,
                          rangeMeters: _radarRangeMeters,
                          isLowPower: _emergencyMode,
                        ),
                      ),
                    );
                  },
                );
              },
            );
          },
        ),
        Positioned(top: 16, child: _buildMeshStatusPill()),
        Positioned(
          bottom: 16,
          right: 16,
          child: FloatingActionButton.small(
            heroTag: 'map_btn',
            backgroundColor: const Color(0xFF00E676),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const MapScreen()),
            ),
            child: const Icon(Icons.map, color: Colors.black),
          ),
        ),
      ],
    );
  }

  void _handleRadarTap(Offset position, Size size, List<MeshNode> nodes) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) * 0.42;

    for (final node in nodes) {
      final nodePosition = RadarPainter.positionFor(
        node: node,
        center: center,
        maxRadius: maxRadius,
        rangeMeters: _radarRangeMeters,
      );

      if ((position - nodePosition).distance < 24) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => NodeDetailsScreen(node: node)),
        );
        return;
      }
    }
  }

  Widget _buildMeshStatusPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Consumer<MeshService>(
        builder: (context, meshService, child) {
          final nodeCount = meshService.currentNodes.length;

          var label = nodeCount == 0
              ? 'SCANNING — NO NODES IN RANGE'
              : 'CONNECTED: $nodeCount NODE${nodeCount == 1 ? '' : 'S'} NEARBY';
          var textColor = Colors.white70;

          switch (meshService.status) {
            case MeshStatus.bluetoothOff:
              label = 'BLUETOOTH IS OFF';
              textColor = Colors.orangeAccent;
              break;
            case MeshStatus.error:
              label = 'PERMISSIONS DENIED';
              textColor = Colors.redAccent;
              break;
            case MeshStatus.initializing:
              label = 'INITIALIZING MESH...';
              break;
            case MeshStatus.scanning:
              break;
          }

          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.bold, color: textColor),
              ),
              if (meshService.status == MeshStatus.error)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: GestureDetector(
                    onTap: openAppSettings,
                    child: const Text(
                      'OPEN SETTINGS',
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.blue,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeaderStatus() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: _emergencyMode ? Colors.black : const Color(0xFF121820),
      child: Row(
        children: [
          const Padding(
            padding: EdgeInsets.only(right: 10),
            child: Image(
              image: AssetImage('assets/branding/splash.png'),
              width: 32,
              height: 32,
              fit: BoxFit.contain,
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Consumer<MeshService>(
                builder: (context, meshService, child) {
                  // Reflects the real radio state rather than a fixed "ACTIVE".
                  final isLive = meshService.status == MeshStatus.scanning;
                  return GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (context) => const NetworkSettingsScreen()),
                      );
                      _loadEmergencyMode();
                    },
                    child: _statusChip(
                      isLive ? 'BLE: ACTIVE' : 'BLE: OFFLINE',
                      isLive ? const Color(0xFF00E676) : Colors.orangeAccent,
                    ),
                  );
                },
              ),
            ),
          ),
          _buildBatteryIndicator(),
          IconButton(
            tooltip: 'Search',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const SearchScreen()),
            ),
            icon: const Icon(Icons.search, color: Colors.white70, size: 20),
          ),
          IconButton(
            tooltip: 'Settings',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (context) => const NetworkSettingsScreen()),
              );
              _loadEmergencyMode();
            },
            icon: const Icon(Icons.settings_outlined, color: Colors.white70, size: 20),
          ),
          IconButton(
            tooltip: 'Profile',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const ProfileScreen()),
            ),
            icon: const Icon(Icons.person_outline, color: Colors.white70, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildBatteryIndicator() {
    final level = _telemetry?.batteryLevel;
    final isLow = level != null && level <= 20;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isLow ? Icons.battery_alert : Icons.battery_3_bar,
          color: isLow ? Colors.redAccent : Colors.greenAccent,
          size: 16,
        ),
        const SizedBox(width: 4),
        Text(
          level == null ? '--%' : '${level.toStringAsFixed(0)}%',
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white70),
        ),
      ],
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
          Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold)),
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
              onPressed: meshService.resolveSOS,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('MARK SOS AS RESOLVED',
                  style: TextStyle(fontWeight: FontWeight.bold)),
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
                    shape:
                        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const SOSTriageScreen()),
                  ),
                  icon: const Icon(Icons.warning_amber_rounded, color: Colors.white),
                  label: const Text('BROADCAST SOS',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00E676),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape:
                        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const OfferHelpScreen()),
                  ),
                  icon: const Icon(Icons.handshake_outlined, color: Colors.black),
                  label: const Text('OFFER HELP',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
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
        final broadcasts = meshService.recentBroadcasts;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _emergencyMode ? Colors.black : const Color(0xFF121820),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            border: _emergencyMode
                ? const Border(top: BorderSide(color: Colors.white12))
                : null,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('RECENT MESH BROADCASTS',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey)),
                    TextButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (context) => const BroadcastLogsScreen()),
                      ),
                      child: const Text('VIEW ALL',
                          style: TextStyle(fontSize: 10, color: Color(0xFF00E676))),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (broadcasts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No recent broadcasts detected.',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  )
                else
                  ...broadcasts.take(2).map(
                        (broadcast) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• ${DateFormat('h:mm a').format(broadcast.timestamp)} | '
                            '${broadcast.senderName}: ${broadcast.preview}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, color: Colors.white70),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class RadarPainter extends CustomPainter {
  final double sweepAngle;
  final List<MeshNode> nodes;
  final double rangeMeters;
  final bool isLowPower;

  RadarPainter({
    required this.sweepAngle,
    required this.nodes,
    required this.rangeMeters,
    this.isLowPower = false,
  });

  /// Shared by the painter and hit-testing so a tap always lands on the blip
  /// that was actually drawn.
  static Offset positionFor({
    required MeshNode node,
    required Offset center,
    required double maxRadius,
    required double rangeMeters,
  }) {
    final normalized = (node.distanceMeters / rangeMeters).clamp(0.1, 1.0);
    final radius = normalized * maxRadius;
    final radians = (node.angleDegrees - 90) * (math.pi / 180);
    return Offset(
      center.dx + radius * math.cos(radians),
      center.dy + radius * math.sin(radians),
    );
  }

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
      canvas.drawLine(Offset(center.dx - maxRadius, center.dy),
          Offset(center.dx + maxRadius, center.dy), gridPaint);
      canvas.drawLine(Offset(center.dx, center.dy - maxRadius),
          Offset(center.dx, center.dy + maxRadius), gridPaint);
    }

    final sweepPaint = Paint()
      ..shader = SweepGradient(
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

    for (final node in nodes) {
      final position = positionFor(
        node: node,
        center: center,
        maxRadius: maxRadius,
        rangeMeters: rangeMeters,
      );
      final nodeColor = node.isDirect ? const Color(0xFF00E676) : Colors.orangeAccent;

      if (node.isDirect && !isLowPower) {
        canvas.drawLine(
          center,
          position,
          Paint()
            ..color = nodeColor.withValues(alpha: 0.3)
            ..strokeWidth = 1.0,
        );
      }

      canvas.drawCircle(position, 5, Paint()..color = nodeColor);
    }
  }

  @override
  bool shouldRepaint(covariant RadarPainter oldDelegate) =>
      oldDelegate.sweepAngle != sweepAngle ||
      oldDelegate.nodes != nodes ||
      oldDelegate.isLowPower != isLowPower;
}
