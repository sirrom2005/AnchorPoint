import 'package:flutter/material.dart';
import 'services/mesh_service.dart';
import 'mesh_node.dart';
import 'node_details_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final MeshService _meshService = MeshService();
  final TextEditingController _controller = TextEditingController();
  List<MeshNode> _results = [];

  void _onSearch(String query) {
    setState(() {
      _results = _meshService.searchResources(query);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Search Mesh (e.g. Water, Power)...',
            border: InputBorder.none,
            hintStyle: TextStyle(color: Colors.grey),
          ),
          onChanged: _onSearch,
        ),
      ),
      body: Column(
        children: [
          if (_controller.text.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.search, size: 80, color: Colors.white.withValues(alpha: 0.1)),
                    const SizedBox(height: 16),
                    const Text('Enter a resource type to search nearby nodes', style: TextStyle(color: Colors.grey)),
                  ],
                ),
              ),
            )
          else if (_results.isEmpty)
            const Expanded(child: Center(child: Text('No nodes found with that resource.')))
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _results.length,
                itemBuilder: (context, index) {
                  final node = _results[index];
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: node.isDirect ? const Color(0xFF00E676).withValues(alpha: 0.2) : Colors.orangeAccent.withValues(alpha: 0.2),
                      child: Icon(Icons.location_on, color: node.isDirect ? const Color(0xFF00E676) : Colors.orangeAccent),
                    ),
                    title: Text(node.id),
                    subtitle: Text('Distance: ${node.distanceMeters.toInt()}m • Resources: ${node.resources.join(", ")}'),
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (context) => NodeDetailsScreen(node: node)));
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}