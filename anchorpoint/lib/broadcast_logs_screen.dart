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
          final broadcasts = meshService.recentBroadcasts;

          if (broadcasts.isEmpty) {
            return const Center(
              child: Text('No broadcasts received yet.',
                  style: TextStyle(color: Colors.grey)),
            );
          }

          return ListView.separated(
            itemCount: broadcasts.length,
            padding: const EdgeInsets.all(16),
            separatorBuilder: (_, _) => const Divider(color: Colors.white10),
            itemBuilder: (context, index) {
              final broadcast = broadcasts[index];
              final accent = broadcast.isUrgent ? Colors.red : Colors.blue;

              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: accent.withValues(alpha: 0.2),
                  child: Icon(
                    broadcast.isUrgent ? Icons.warning : Icons.info,
                    size: 16,
                    color: accent,
                  ),
                ),
                title: Text('${broadcast.senderName}: "${broadcast.content}"'),
                subtitle: Text(
                  '${broadcast.label} • ${DateFormat('h:mm a').format(broadcast.timestamp)}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
