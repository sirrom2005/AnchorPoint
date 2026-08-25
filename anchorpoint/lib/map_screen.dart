import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'services/mesh_service.dart';
import 'services/map_service.dart';
import 'services/service_locator.dart';
import 'node_details_screen.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();
  bool _isDownloading = false;

  void _downloadRegion() async {
    setState(() => _isDownloading = true);
    
    try {
      final center = _mapController.camera.center;
      await sl<MapService>().downloadCurrentRegion(
        center,
        2.0, // 2km radius
        13,  // min zoom
        17,  // max zoom
      );
      
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Region cached successfully! Ready for offline.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error caching region: $e')),
      );
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodes = sl<MeshService>().currentNodes;
    const center = LatLng(MeshService.centerLat, MeshService.centerLon);

    return Scaffold(
      appBar: AppBar(
        title: const Text('OFFLINE MESH MAP', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF121820),
        actions: [
          if (_isDownloading)
            const Center(child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E676))),
            ))
          else
            IconButton(
              onPressed: _downloadRegion,
              icon: const Icon(Icons.download_for_offline, color: Color(0xFF00E676)),
              tooltip: 'Cache this region',
            ),
        ],
      ),
      body: FlutterMap(
        mapController: _mapController,
        options: const MapOptions(
          initialCenter: center,
          initialZoom: 15.0,
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.anchorpoint.app',
            tileProvider: sl<MapService>().getTileProvider(),
          ),
          PolylineLayer(
            polylines: nodes.map((node) {
              final start = LatLng(node.latitude, node.longitude);
              LatLng end;
              
              if (node.isDirect) {
                end = center;
              } else if (node.relayNodeId != null) {
                try {
                  final relay = nodes.firstWhere((n) => n.id == node.relayNodeId);
                  end = LatLng(relay.latitude, relay.longitude);
                } catch (e) {
                  return Polyline(points: [], strokeWidth: 0);
                }
              } else {
                return Polyline(points: [], strokeWidth: 0);
              }

              return Polyline(
                points: [start, end],
                color: node.isDirect 
                  ? const Color(0xFF00E676).withValues(alpha: 0.5) 
                  : Colors.orangeAccent.withValues(alpha: 0.5),
                strokeWidth: 2.0,
                isDotted: !node.isDirect,
              );
            }).toList(),
          ),
          MarkerLayer(
            markers: [
              Marker(
                point: center,
                width: 40,
                height: 40,
                child: const Icon(Icons.my_location, color: Colors.blue, size: 30),
              ),
              ...nodes.map((node) {
                final color = node.isDirect ? const Color(0xFF00E676) : Colors.orangeAccent;
                return Marker(
                  point: LatLng(node.latitude, node.longitude),
                  width: 40,
                  height: 40,
                  child: GestureDetector(
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (context) => NodeDetailsScreen(node: node)));
                    },
                    child: Icon(Icons.location_on, color: color, size: 30),
                  ),
                );
              }),
            ],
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