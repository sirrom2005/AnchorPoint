import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'mesh_broadcast.dart';
import 'services/mesh_service.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reads the shared instance from the widget tree. Constructing MeshService
    // directly here spun up a second mesh stack, duplicating the BLE engine and
    // its listeners every time this screen opened.
    final results = context.watch<MeshService>().searchBroadcasts(_query);

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Search mesh broadcasts (e.g. Water, Power)...',
            border: InputBorder.none,
            hintStyle: TextStyle(color: Colors.grey),
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      body: _buildBody(results),
    );
  }

  Widget _buildBody(List<MeshBroadcast> results) {
    if (_query.trim().isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search, size: 80, color: Colors.white.withValues(alpha: 0.1)),
            const SizedBox(height: 16),
            const Text(
              'Search resources and emergencies\nheard on the mesh',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      );
    }

    if (results.isEmpty) {
      return const Center(
        child: Text('Nothing on the mesh matches that yet.',
            style: TextStyle(color: Colors.grey)),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: results.length,
      separatorBuilder: (_, _) => const Divider(color: Colors.white10),
      itemBuilder: (context, index) {
        final result = results[index];
        final accent =
            result.isUrgent ? const Color(0xFFFF3344) : const Color(0xFF00E676);

        return ListTile(
          leading: CircleAvatar(
            backgroundColor: accent.withValues(alpha: 0.2),
            child: Icon(
              result.isUrgent ? Icons.warning_amber_rounded : Icons.inventory_2_outlined,
              color: accent,
              size: 18,
            ),
          ),
          title: Text(result.content, style: const TextStyle(fontSize: 14)),
          subtitle: Text(
            '${result.senderName} • ${DateFormat('h:mm a').format(result.timestamp)}',
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
        );
      },
    );
  }
}
