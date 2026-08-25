import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'services/mesh_service.dart';
import 'node_details_screen.dart';

class MapScreen extends StatelessWidget {
  const MapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final meshService = MeshService();
    final nodes = meshService.currentNodes;
    final center = LatLng(MeshService.centerLat, MeshService.centerLon);

    return Scaffold(
      appBar: AppBar(
        title: const Text('GEOGRAPHIC MESH MAP', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF121820),
      ),
      body: FlutterMap(
        options: MapOptions(
          initialCenter: center,
          initialZoom: 15.0,
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.anchorpoint.app',
          ),
          PolylineLayer(
            polylines: nodes.map((node) {
              final start = LatLng(node.latitude, node.longitude);
              LatLng end;
              
              if (node.isDirect) {
                end = center;
              } else if (node.relayNodeId != null) {
                final relay = nodes.firstWhere((n) => n.id == node.relayNodeId);
                end = LatLng(relay.latitude, relay.longitude);
              } else {
                return Polyline(points: [], strokeWidth: 0); // No line
              }

              return Polyline(
                points: [start, end],
                color: node.isDirect ? const Color(0xFF00E676).withValues(alpha: 0.5) : Colors.orangeAccent.withValues(alpha: 0.5),
                strokeWidth: 2.0,
                isDotted: !node.isDirect,
              );
            }).toList(),
          ),
          MarkerLayer(
            markers: [
              // User Marker
              Marker(
                point: center,
                width: 40,
                height: 40,
                child: const Icon(Icons.my_location, color: Colors.blue, size: 30),
              ),
              // Node Markers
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