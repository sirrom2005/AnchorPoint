import 'package:flutter/material.dart';
import 'services/encryption_service.dart';
import 'services/mesh_engine.dart';
import 'services/service_locator.dart';
import 'services/storage_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final List<String> _roles = ['GENERAL VOLUNTEER', 'MEDICAL PROFESSIONAL', 'SEARCH & RESCUE', 'COMMUNICATIONS', 'LOGISTICS'];
  String _selectedRole = 'GENERAL VOLUNTEER';
  final TextEditingController _nameController = TextEditingController();
  final StorageService _storageService = sl<StorageService>();

  String _deviceId = '';
  String? _fingerprint;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final profile = await _storageService.getProfile();
    final deviceId = await _storageService.getDeviceId();
    final fingerprint = await sl<EncryptionService>().fingerprint();
    if (!mounted) return;

    setState(() {
      _nameController.text = profile['name']!;
      _selectedRole = profile['role']!;
      _deviceId = deviceId;
      _fingerprint = fingerprint;
    });
  }

  Future<void> _saveProfile() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a display name so peers can identify you.')),
      );
      return;
    }

    // Captured before the pop; resolving the messenger afterwards found a
    // dead context and silently dropped the confirmation.
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    await _storageService.saveProfile(name, _selectedRole);
    // Peers read the display name from the identity characteristic, so the
    // advert has to be refreshed for the change to propagate.
    await sl<MeshEngine>().refreshIdentity();

    if (!mounted) return;
    navigator.pop();
    messenger.showSnackBar(const SnackBar(content: Text('Profile saved.')));
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('MY IDENTITY'), centerTitle: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 50,
                    backgroundColor: Color(0xFF121820),
                    child: Icon(Icons.person, size: 50, color: Colors.white70),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(0xFF00E676),
                      child: Icon(Icons.edit, size: 16, color: Colors.black),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 30),
            const Text('DISPLAY NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
            const SizedBox(height: 8),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF121820),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
            const SizedBox(height: 20),
            const Text('NETWORK ROLE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF121820),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white12),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedRole,
                  isExpanded: true,
                  dropdownColor: const Color(0xFF121820),
                  items: _roles.map((role) {
                    return DropdownMenuItem(value: role, child: Text(role));
                  }).toList(),
                  onChanged: (val) => setState(() => _selectedRole = val!),
                ),
              ),
            ),
            const SizedBox(height: 30),
            const Text('MESH IDENTITY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
            const SizedBox(height: 8),
            // Real values replacing the previously hardcoded "verified" badges.
            _identityRow('Mesh ID', _deviceId.isEmpty ? '...' : _deviceId),
            _identityRow('Session Key', _fingerprint ?? 'generating...'),
            const SizedBox(height: 8),
            const Text(
              'Your Mesh ID identifies this device to peers and does not change. '
              'The session key is regenerated each time the app starts.',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
            const SizedBox(height: 40),
            ElevatedButton(
              onPressed: _saveProfile,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00E676),
                foregroundColor: Colors.black,
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('SAVE PROFILE', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _identityRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}