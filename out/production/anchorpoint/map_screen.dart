import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'mesh_node.dart';
import 'services/mesh_service.dart';
import 'services/map_service.dart';
import 'services/telemetry_service.dart';
import 'services/service_locator.dart';
import 'node_details_screen.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const Distance _geo = Distance();

  final MapController _mapController = MapController();
  StreamSubscription<TelemetryData>? _telemetrySubscription;

  TelemetryData? _telemetry;
  bool _isDownloading = false;
  double _downloadProgress = 0;

  @override
  void initState() {
    super.initState();
    _telemetry = sl<TelemetryService>().latest;
    _telemetrySubscription = sl<TelemetryService>().telemetryStream.listen((data) {
      if (mounted) setState(() => _telemetry = data);
    });
  }

  @override
  void dispose() {
    _telemetrySubscription?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  LatLng? get _selfPosition {
    final telemetry = _telemetry;
    if (telemetry == null || !telemetry.hasFix) return null;
    return LatLng(telemetry.latitude, telemetry.longitude);
  }

  /// BLE gives distance (via RSSI) but no bearing, so peers are projected onto
  /// the same stable pseudo-bearing the radar uses. Previously every node was
  /// pinned at (0, 0) in the Atlantic.
  LatLng _projectNode(MeshNode node, LatLng origin) {
    return _geo.offset(origin, node.distanceMeters, node.angleDegrees);
  }

  Future<void> _downloadRegion() async {
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0;
    });

    final messenger = ScaffoldMessenger.of(context);

    try {
      await sl<MapService>().downloadCurrentRegion(
        _mapController.camera.center,
        2.0,
        13,
        17,
        onProgress: (percentage) {
          if (mounted) setState(() => _downloadProgress = percentage);
        },
      );

      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Region cached. Available offline.')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Could not cache region: $e')));
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodes = context.watch<MeshService>().currentNodes;
    final self = _selfPosition;

    return Scaffold(
      appBar: AppBar(
        title: const Text('OFFLINE MESH MAP',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF121820),
        actions: [
          if (_isDownloading)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: const Color(0xFF00E676),
                    value: _downloadProgress <= 0 ? null : _downloadProgress / 100,
                  ),
                ),
              ),
            )
          else
            IconButton(
              onPressed: _downloadRegion,
              icon: const Icon(Icons.download_for_offline, color: Color(0xFF00E676)),
              tooltip: 'Cache this region',
            ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: self ?? const LatLng(0, 0),
              initialZoom: self == null ? 2.0 : 15.0,
            ),
            children: [
              TileLayer(
                urlTemplate: MapService.tileUrlTemplate,
                userAgentPackageName: MapService.userAgent,
                tileProvider: sl<MapService>().getTileProvider(),
              ),
              if (self != null) ...[
                PolylineLayer(
                  polylines: nodes
                      .map((node) => Polyline(
                            points: [self, _projectNode(node, self)],
                            color: const Color(0xFF00E676).withValues(alpha: 0.5),
                            strokeWidth: 2.0,
                          ))
                      .toList(),
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: self,
                      width: 40,
                      height: 40,
                      child: const Icon(Icons.my_location, color: Colors.blue, size: 30),
                    ),
                    ...nodes.map((node) {
                      final color = node.isDirect
                          ? const Color(0xFF00E676)
                          : Colors.orangeAccent;
                      return Marker(
                        point: _projectNode(node, self),
                        width: 40,
                        height: 40,
                        child: GestureDetector(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (context) => NodeDetailsScreen(node: node)),
                          ),
                          child: Icon(Icons.location_on, color: color, size: 30),
                        ),
                      );
                    }),
                  ],
                ),
              ],
            ],
          ),
          if (self == null)
            Positioned(
              left: 16,
              right: 16,
              top: 16,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orangeAccent),
                ),
                child: const Text(
                  'Waiting for a GPS fix. Node positions are estimated from '
                  'signal strength once your location is known.',
                  style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
                ),
              ),
            ),
          if (_isDownloading)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Caching tiles: ${_downloadProgress.toStringAsFixed(0)}%',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF00E676)),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.pop(context),
        backgroundColor: const Color(0xFF00E676),
        child: const Icon(Icons.radar, color: Colors.black),
      ),
    );
  }
}
