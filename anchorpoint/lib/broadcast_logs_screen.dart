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
              final accent = broadcast.isUrgent
                  ? const Color(0xFFFF3344)
                  : const Color(0xFF00E676);
              final details = broadcast.details;

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      backgroundColor: accent.withValues(alpha: 0.2),
                      child: Icon(
                        broadcast.isUrgent ? Icons.warning : Icons.info,
                        size: 16,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            broadcast.senderName,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${broadcast.label} • ${details.type} • ${DateFormat('h:mm a').format(broadcast.timestamp)}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                          if (broadcast.isUrgent) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (details.headcount != null)
                                  _chip(
                                    accent,
                                    Icons.groups_outlined,
                                    '${details.headcount} ${details.headcount == 1 ? 'person' : 'people'}',
                                  ),
                                if (details.needsOxygen)
                                  _chip(accent, Icons.air, 'Oxygen / power'),
                                if (details.needsFormula)
                                  _chip(accent, Icons.child_care_outlined,
                                      'Infant care'),
                              ],
                            ),
                            if (details.location != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                details.location!,
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.white54),
                              ),
                            ],
                          ],
                          if (details.notes.isNotEmpty || !broadcast.isUrgent) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.28),
                                ),
                              ),
                              child: Text(
                                broadcast.isUrgent
                                    ? details.notes
                                    : broadcast.content,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.35,
                                  color: Colors.white.withValues(alpha: 0.88),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _chip(Color accent, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: accent),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}
