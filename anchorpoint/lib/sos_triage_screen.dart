import 'package:flutter/material.dart';
import 'services/storage_service.dart';
import 'services/telemetry_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class SOSTriageScreen extends StatefulWidget {
  const SOSTriageScreen({super.key});

  @override
  State<SOSTriageScreen> createState() => _SOSTriageScreenState();
}

class _SOSTriageScreenState extends State<SOSTriageScreen> {
  final StorageService _storageService = sl<StorageService>();
  
  String _selectedCategory = 'MEDICAL';
  int _headcount = 1;
  bool _requiresOxygen = false;
  bool _requiresInfantFormula = false;
  final TextEditingController _notesController = TextEditingController();

  double _dragPosition = 0.0;
  final double _sliderWidth = 280.0;
  TelemetryData? _currentTelemetry;
  bool _isDispatching = false;

  @override
  void initState() {
    super.initState();
    final telemetry = sl<TelemetryService>();
    _currentTelemetry = telemetry.latest;
    telemetry.refresh().then((data) {
      if (mounted) setState(() => _currentTelemetry = data);
    });
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFFF3344),
        title: const Text('EMERGENCY DISPATCH', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFF3344).withValues(alpha: 0.1),
                border: Border.all(color: const Color(0xFFFF3344)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.my_location, color: Color(0xFFFF3344)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _locationLabel(),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            const Text('SELECT EMERGENCY TYPE:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
            const SizedBox(height: 10),

            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              childAspectRatio: 1.8,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              children: [
                _buildCategoryCard('MEDICAL', '🚑 Medical', Colors.red),
                _buildCategoryCard('RESCUE', '🧗 Rescue', Colors.orange),
                _buildCategoryCard('UTILITY', '🔥 Utility', Colors.amber),
                _buildCategoryCard('SHELTER', '⛺ Shelter', Colors.blue),
              ],
            ),
            const SizedBox(height: 20),

            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Headcount Needing Assistance:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => setState(() => _headcount = (_headcount > 1) ? _headcount - 1 : 1),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text('$_headcount', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    IconButton(
                      onPressed: () => setState(() => _headcount++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(color: Colors.white24),

            CheckboxListTile(
              title: const Text('Requires Oxygen / Power-Dependent Device', style: TextStyle(fontSize: 13)),
              value: _requiresOxygen,
              onChanged: (val) => setState(() => _requiresOxygen = val ?? false),
              activeColor: const Color(0xFFFF3344),
            ),
            CheckboxListTile(
              title: const Text('Infant Formula or Specific Care Needed', style: TextStyle(fontSize: 13)),
              value: _requiresInfantFormula,
              onChanged: (val) => setState(() => _requiresInfantFormula = val ?? false),
              activeColor: const Color(0xFFFF3344),
            ),
            const SizedBox(height: 10),

            TextField(
              controller: _notesController,
              maxLines: 2,
              maxLength: 120,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Additional notes (e.g., Insulin storage failing)...',
                hintStyle: const TextStyle(fontSize: 12),
                filled: true,
                fillColor: const Color(0xFF121820),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                counterStyle: const TextStyle(fontSize: 9, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 30),

            Center(
              child: Container(
                width: _sliderWidth,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFF121820),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: const Color(0xFFFF3344)),
                ),
                child: Stack(
                  children: [
                    const Center(
                      child: Text(
                        'SLIDE TO BROADCAST SOS >>>',
                        style: TextStyle(color: Color(0xFFFF3344), fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                    Positioned(
                      left: _dragPosition,
                      child: GestureDetector(
                        onHorizontalDragUpdate: _isDispatching
                            ? null
                            : (details) {
                                setState(() {
                                  _dragPosition += details.delta.dx;
                                  _dragPosition =
                                      _dragPosition.clamp(0.0, _sliderWidth - 56.0);
                                });
                              },
                        onHorizontalDragEnd: _isDispatching
                            ? null
                            : (details) {
                                if (_dragPosition > _sliderWidth - 70) {
                                  _dispatchSOSAlert();
                                } else {
                                  setState(() => _dragPosition = 0.0);
                                }
                              },
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFF3344),
                            shape: BoxShape.circle,
                          ),
                          child: _isDispatching
                              ? const Padding(
                                  padding: EdgeInsets.all(18),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.arrow_forward_rounded,
                                  color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Shows real coordinates or says so plainly. Previously a fixed fallback was
  /// rendered as though it were a GPS fix.
  String _locationLabel() {
    final telemetry = _currentTelemetry;
    if (telemetry == null) return 'Location: acquiring GPS fix...';
    if (!telemetry.hasFix) {
      return 'Location: unavailable — enable location to attach coordinates';
    }

    final lat = telemetry.latitude;
    final lon = telemetry.longitude;
    final latLabel = '${lat.abs().toStringAsFixed(4)}° ${lat >= 0 ? 'N' : 'S'}';
    final lonLabel = '${lon.abs().toStringAsFixed(4)}° ${lon >= 0 ? 'E' : 'W'}';
    return 'Location: $latLabel, $lonLabel\n'
        'Accuracy: ~${telemetry.accuracyMeters.toStringAsFixed(0)}m';
  }

  Widget _buildCategoryCard(String key, String label, Color color) {
    final isSelected = _selectedCategory == key;
    return GestureDetector(
      onTap: () => setState(() => _selectedCategory = key),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isSelected ? color.withValues(alpha: 0.2) : const Color(0xFF121820),
          border: Border.all(color: isSelected ? color : Colors.white12, width: isSelected ? 2 : 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: isSelected ? color : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _dispatchSOSAlert() async {
    if (_isDispatching) return;
    setState(() => _isDispatching = true);

    final sosRequest = {
      'category': _selectedCategory,
      'headcount': _headcount,
      'requiresOxygen': _requiresOxygen,
      'requiresInfantFormula': _requiresInfantFormula,
      'notes': _notesController.text,
      'latitude': _currentTelemetry?.latitude,
      'longitude': _currentTelemetry?.longitude,
    };

    // Resolved before awaiting so the confirmation lands on the dashboard's
    // messenger after this screen is popped.
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    await _storageService.saveSOSRequest(sosRequest);
    final peerCount = await sl<MeshService>().broadcastSOS(sosRequest);

    if (!mounted) return;
    navigator.pop();

    // The sender gets this quiet confirmation only. Raising the full-screen
    // alarm overlay for your own emergency was alarming and unhelpful.
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF14361F),
        duration: const Duration(seconds: 5),
        content: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: Color(0xFF00E676), size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                peerCount > 0
                    ? 'SOS created. Relaying to $peerCount nearby node${peerCount == 1 ? '' : 's'}.'
                    : 'SOS created. It will relay as soon as a node is in range.',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}