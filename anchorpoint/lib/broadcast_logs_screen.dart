import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'services/mesh_service.dart';

class BroadcastLogsScreen extends StatelessWidget {
  const BroadcastLogsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('RECENT BROADCASTS'), centerTitle: true),
      body: Consumer<MeshService>(
        builder: (context, meshService, child) {
          final broadcasts = meshService.getRecentBroadcasts();

          if (broadcasts.isEmpty) {
            return const Center(
              child: Text('No broadcasts received yet.', style: TextStyle(color: Colors.grey)),
            );
          }

          return ListView.separated(
            itemCount: broadcasts.length,
            padding: const EdgeInsets.all(16),
            separatorBuilder: (_, __) => const Divider(color: Colors.white10),
            itemBuilder: (context, index) {
              final b = broadcasts[index];
              final isUrgent = b['isUrgent'] ?? false;
              final timeStr = DateFormat('h:mm a').format(b['timestamp']);
              
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: isUrgent ? Colors.red.withValues(alpha: 0.2) : Colors.blue.withValues(alpha: 0.2),
                  child: Icon(isUrgent ? Icons.warning : Icons.info, size: 16, color: isUrgent ? Colors.red : Colors.blue),
                ),
                title: Text('${b['nodeId']}: "${b['content']}"'),
                subtitle: Text('$timeStr'),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
              );
            },
          );
        },
      ),
    );
  }
}