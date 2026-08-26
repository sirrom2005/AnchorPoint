import 'package:flutter/material.dart';
import 'chat_screen.dart';
import 'mesh_node.dart';

class NodeDetailsScreen extends StatelessWidget {
  final MeshNode node;
  const NodeDetailsScreen({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final accent = node.isDirect ? const Color(0xFF00E676) : Colors.orange;

    return Scaffold(
      appBar: AppBar(title: Text('DEVICE: ${node.id}'), centerTitle: true),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            color: accent.withValues(alpha: 0.1),
            child: Column(
              children: [
                Icon(Icons.cell_tower, size: 64, color: accent),
                const SizedBox(height: 16),
                Text(
                  node.isDirect ? 'DIRECT PEER' : 'MULTI-HOP NODE',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, letterSpacing: 1.2),
                ),
              ],
            ),
          ),
          _row('Mesh ID', node.stableId ?? 'Not yet exchanged'),
          _row('Distance', '~${node.distanceMeters.toStringAsFixed(0)}m'),
          _row('Hops from You', '${node.hops}'),
          // Measured from the advertisement rather than simulated.
          _row(
            'Signal Strength',
            '${node.rssi} dBm',
            valueColor: node.rssi > -80 ? const Color(0xFF00E676) : Colors.orange,
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: SafeArea(
              top: false,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => ChatScreen(node: node)),
                ),
                icon: const Icon(Icons.chat_bubble_outline),
                label: const Text('OPEN P2P CHAT CHANNEL'),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value, {Color? valueColor}) {
    return ListTile(
      title: Text(label),
      trailing: Text(
        value,
        style: TextStyle(fontWeight: FontWeight.bold, color: valueColor),
      ),
    );
  }
}
