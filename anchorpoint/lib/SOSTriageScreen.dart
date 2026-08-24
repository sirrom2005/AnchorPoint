import 'package:flutter/material.dart';

class SOSTriageScreen extends StatefulWidget {
  const SOSTriageScreen({super.key});

  @override
  State<SOSTriageScreen> createState() => _SOSTriageScreenState();
}

class _SOSTriageScreenState extends State<SOSTriageScreen> {
  String _selectedCategory = 'MEDICAL';
  int _headcount = 1;
  bool _requiresOxygen = false;
  bool _requiresInfantFormula = false;
  final TextEditingController _notesController = TextEditingController();

  double _dragPosition = 0.0;
  final double _sliderWidth = 280.0;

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
                color: const Color(0xFFFF3344).withOpacity(0.1),
                border: Border.all(color: const Color(0xFFFF3344)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                children: [
                  Icon(Icons.my_location, color: Color(0xFFFF3344)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Location: 17.9712° N, 76.7928° W\nGeohash: d71r9 (Accuracy: ~150m)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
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
              childAspectRatio: 2.2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              children: [
                _buildCategoryCard('MEDICAL', '🚑 Medical Crisis', Colors.red),
                _buildCategoryCard('RESCUE', '🧗 Trapped / Rescue', Colors.orange),
                _buildCategoryCard('UTILITY', '🔥 Fire / Utility', Colors.amber),
                _buildCategoryCard('SHELTER', '⛺ Shelter Needed', Colors.blue),
              ],
            ),
            const SizedBox(height: 20),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Headcount Needing Assistance:', style: TextStyle(fontWeight: FontWeight.bold)),
                Row(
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
              decoration: InputDecoration(
                hintText: 'Additional notes (e.g., Insulin storage failing)...',
                filled: true,
                fillColor: const Color(0xFF121820),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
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
                        onHorizontalDragUpdate: (details) {
                          setState(() {
                            _dragPosition += details.delta.dx;
                            _dragPosition = _dragPosition.clamp(0.0, _sliderWidth - 56.0);
                          });
                        },
                        onHorizontalDragEnd: (details) {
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
                          child: const Icon(Icons.arrow_forward_rounded, color: Colors.white),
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

  Widget _buildCategoryCard(String key, String label, Color color) {
    final isSelected = _selectedCategory == key;
    return GestureDetector(
      onTap: () => setState(() => _selectedCategory = key),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.2) : const Color(0xFF121820),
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

  void _dispatchSOSAlert() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF121820),
        title: const Text('🚨 SOS BROADCAST ACTIVE', style: TextStyle(color: Color(0xFFFF3344))),
        content: Text(
          'Emergency signal ($_selectedCategory) relayed to all nearby mesh nodes.\n\nHeadcount: $_headcount\nDependencies flagged: ${_requiresOxygen || _requiresInfantFormula ? "Yes" : "None"}',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
            child: const Text('OK', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}