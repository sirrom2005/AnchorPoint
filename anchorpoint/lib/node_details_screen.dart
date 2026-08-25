import 'package:flutter/material.dart';
import 'chat_screen.dart';
import 'mesh_node.dart';
import 'services/telemetry_service.dart';

class NodeDetailsScreen extends StatelessWidget {
  final MeshNode node;
  const NodeDetailsScreen({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final telemetryService = TelemetryService();
    final signal = telemetryService.getSignalStrength(node.id);

    return Scaffold(
      appBar: AppBar(title: Text('DEVICE: ${node.id}'), centerTitle: true),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            color: node.isDirect ? const Color(0xFF00E676).withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
            child: Column(
              children: [
                Icon(Icons.cell_tower, size: 64, color: node.isDirect ? const Color(0xFF00E676) : Colors.orange),
                const SizedBox(height: 16),
                Text(node.isDirect ? 'DIRECT PEER' : 'MULTI-HOP NODE', style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2)),
              ],
            ),
          ),
          ListTile(
            title: const Text('Distance'),
            trailing: Text('${node.distanceMeters.toInt()}m', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          ListTile(
            title: const Text('Hops from You'),
            trailing: Text('${node.hops}', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          ListTile(
            title: const Text('Signal Strength'),
            trailing: Text('${signal.toInt()} dBm', style: TextStyle(fontWeight: FontWeight.bold, color: signal > -80 ? const Color(0xFF00E676) : Colors.orange)),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => ChatScreen(nodeId: node.id, remoteId: node.remoteId))),
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('OPEN P2P CHAT CHANNEL'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
            ),
          )
        ],
      ),
    );
  }
}