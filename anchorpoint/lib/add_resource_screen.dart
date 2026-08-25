import 'package:flutter/material.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class AddResourceScreen extends StatefulWidget {
  const AddResourceScreen({super.key});

  @override
  State<AddResourceScreen> createState() => _AddResourceScreenState();
}

class _AddResourceScreenState extends State<AddResourceScreen> {
  final StorageService _storageService = StorageService();
  String _selectedResource = 'WATER';
  final TextEditingController _detailsController = TextEditingController();

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('POST RESOURCES'), centerTitle: true),
      body: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('WHAT CAN YOU PROVIDE?', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              children: ['WATER', 'POWER', 'FIRST AID', 'TOOLS', 'SHELTER'].map((type) {
                final isSelected = _selectedResource == type;
                return ChoiceChip(
                  label: Text(type),
                  selected: isSelected,
                  onSelected: (val) => setState(() => _selectedResource = type),
                  selectedColor: const Color(0xFF00E676).withValues(alpha: 0.3),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _detailsController,
              maxLines: 3,
              maxLength: 120,
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(
                hintText: 'Details (e.g., "Have 10L clean water, sector 4 bridge")',
                hintStyle: TextStyle(fontSize: 13),
                filled: true,
                fillColor: Color(0xFF121820),
                border: OutlineInputBorder(),
                counterStyle: TextStyle(fontSize: 9, color: Colors.grey),
              ),
            ),
            const Spacer(),
            ElevatedButton(
              onPressed: () async {
                final resource = {
                  'type': _selectedResource,
                  'details': _detailsController.text,
                };
                
                await _storageService.saveResource(resource);
                await sl<MeshService>().broadcastResource(resource);
                
                if (mounted) Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00E676),
                foregroundColor: Colors.black,
                minimumSize: const Size(double.infinity, 54),
              ),
              child: const Text('PUBLISH TO MESH', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}