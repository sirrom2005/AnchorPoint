import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'add_resource_screen.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class OfferHelpScreen extends StatefulWidget {
  const OfferHelpScreen({super.key});

  @override
  State<OfferHelpScreen> createState() => _OfferHelpScreenState();
}

class _OfferHelpScreenState extends State<OfferHelpScreen> {
  final StorageService _storageService = sl<StorageService>();
  final MeshService _meshService = sl<MeshService>();
  bool _isAvailable = true;

  List<Map<String, dynamic>> _activeRequests = [];

  @override
  void initState() {
    super.initState();
    _activeRequests = _meshService.getActiveRequests();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final status = await _storageService.getVolunteerStatus();
    if (mounted) {
      setState(() => _isAvailable = status);
    }
  }

  Future<void> _toggleStatus(bool val) async {
    setState(() => _isAvailable = val);
    await _storageService.setVolunteerStatus(val);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF00E676),
        foregroundColor: Colors.black,
        title: const Text('VOLUNTEER DASHBOARD', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: true,
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            color: const Color(0xFF00E676).withValues(alpha: 0.1),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Color(0xFF00E676)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'STATUS: ${_isAvailable ? "READY TO HELP" : "OFFLINE"}',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF00E676)),
                      ),
                      Text(
                        'You are visible to nodes within 1.2km.',
                        style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.7)),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isAvailable,
                  onChanged: _toggleStatus,
                  activeColor: const Color(0xFF00E676),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(16.0),
            child: Row(
              children: [
                Text('ACTIVE REQUESTS NEARBY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
                Spacer(),
                Icon(Icons.filter_list, size: 14, color: Colors.grey),
              ],
            ),
          ),
          Expanded(
            child: _activeRequests.isEmpty 
              ? const Center(child: Text('No active help requests nearby.', style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                itemCount: _activeRequests.length,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemBuilder: (context, index) {
                  final request = _activeRequests[index];
                  return _buildRequestCard(request);
                },
              ),
          ),
          _buildPostHelpButton(),
        ],
      ),
    );
  }

  Widget _buildRequestCard(Map<String, dynamic> request) {
    Color urgencyColor = Colors.green;
    if (request['urgency'] == 'HIGH') urgencyColor = const Color(0xFFFF3344);
    if (request['urgency'] == 'MEDIUM') urgencyColor = Colors.orange;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF121820),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${request['type']} • ${request['nodeId']}',
                  style: TextStyle(color: urgencyColor, fontWeight: FontWeight.bold, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(DateFormat('h:mm a').format(request['timestamp'] as DateTime), style: const TextStyle(color: Colors.grey, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            request['message'],
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.location_on_outlined, size: 14, color: Colors.grey),
              const SizedBox(width: 4),
              Text(request['distance'], style: const TextStyle(color: Colors.grey, fontSize: 12)),
              const Spacer(),
              SizedBox(
                height: 32,
                child: TextButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const AddResourceScreen())),
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xFF00E676).withValues(alpha: 0.1),
                    foregroundColor: const Color(0xFF00E676),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('RESPOND', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPostHelpButton() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: Color(0xFF121820),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: ElevatedButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const AddResourceScreen())),
        icon: const Icon(Icons.add_circle_outline, size: 18),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white10,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        label: const Text('POST AVAILABLE RESOURCES', style: TextStyle(fontSize: 13)),
      ),
    );
  }
}