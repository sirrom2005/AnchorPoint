import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'services/mesh_service.dart';

class BroadcastLogsScreen extends StatelessWidget {
  const BroadcastLogsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final meshService = MeshService();
    // In a real app, this would be a much larger history list from StorageService
    final broadcasts = meshService.getRecentBroadcasts();

    return Scaffold(
      appBar: AppBar(title: const Text('RECENT BROADCASTS'), centerTitle: true),
      body: ListView.separated(
        itemCount: broadcasts.length,
        separatorBuilder: (_, __) => const Divider(color: Colors.white10),
        itemBuilder: (context, index) {
          final b = broadcasts[index];
          final timeStr = DateFormat('h:mm a').format(b.timestamp);
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: b.isUrgent ? Colors.red.withValues(alpha: 0.2) : Colors.blue.withValues(alpha: 0.2),
              child: Icon(b.isUrgent ? Icons.warning : Icons.info, size: 16, color: b.isUrgent ? Colors.red : Colors.blue),
            ),
            title: Text('${b.nodeId}: "${b.content}"'),
            subtitle: Text('$timeStr • Signal: ${b.signalStrength.toInt()}dBm'),
            trailing: const Icon(Icons.chevron_right, color: Colors.grey),
          );
        },
      ),
    );
  }
}