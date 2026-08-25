import 'package:flutter/material.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/mesh_engine.dart';
import 'services/map_service.dart';
import 'services/service_locator.dart';

class NetworkSettingsScreen extends StatefulWidget {
  const NetworkSettingsScreen({super.key});

  @override
  State<NetworkSettingsScreen> createState() => _NetworkSettingsScreenState();
}

class _NetworkSettingsScreenState extends State<NetworkSettingsScreen> {
  final StorageService _storageService = sl<StorageService>();
  final MapService _mapService = sl<MapService>();
  
  bool _bleEnabled = true;
  bool _wifiEnabled = false;
  bool _emergencyMode = false;
  double _txPower = 0.7;
  String _cacheSize = 'Checking...';

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _updateCacheSize();
  }

  Future<void> _loadSettings() async {
    final ble = await _storageService.getBleEnabled();
    final wifi = await _storageService.getWifiEnabled();
    final mode = await _storageService.getEmergencyMode();
    final power = await _storageService.getTxPower();
    
    setState(() {
      _bleEnabled = ble;
      _wifiEnabled = wifi;
      _emergencyMode = mode;
      _txPower = power;
    });
  }

  Future<void> _updateCacheSize() async {
    final size = await _mapService.getCacheSize();
    setState(() => _cacheSize = size);
  }

  Future<void> _toggleBle(bool val) async {
    setState(() => _bleEnabled = val);
    await _storageService.setBleEnabled(val);
    if (val) {
      sl<MeshEngine>().start();
    } else {
      sl<MeshEngine>().stop();
    }
  }

  Future<void> _toggleWifi(bool val) async {
    setState(() => _wifiEnabled = val);
    await _storageService.setWifiEnabled(val);
  }

  Future<void> _updatePower(double val) async {
    setState(() => _txPower = val);
    await _storageService.setTxPower(val);
  }

  Future<void> _toggleEmergencyMode(bool val) async {
    setState(() => _emergencyMode = val);
    await _storageService.setEmergencyMode(val);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Emergency Mode ${val ? "Enabled" : "Disabled"}.')),
    );
  }

  Future<void> _clearMapCache() async {
    await _mapService.clearCache();
    await _updateCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Map cache cleared.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('NETWORK CONFIG'), centerTitle: true),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildSectionHeader('HARDWARE ADAPTERS'),
          SwitchListTile(
            title: const Text('Bluetooth Low Energy (BLE)'),
            subtitle: const Text('Primary mesh transport. Low power consumption.'),
            value: _bleEnabled,
            onChanged: _toggleBle,
          ),
          SwitchListTile(
            title: const Text('Wi-Fi Direct / Hotspot'),
            subtitle: const Text('High bandwidth transport. Heavy battery impact.'),
            value: _wifiEnabled,
            onChanged: _toggleWifi,
          ),
          const Divider(),
          _buildSectionHeader('TRANSMISSION POWER'),
          Slider(
            value: _txPower,
            onChanged: _updatePower,
            activeColor: const Color(0xFF00E676),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Estimated Range: ${(500 + (_txPower * 1000)).toInt()} meters',
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
          const SizedBox(height: 30),
          _buildSectionHeader('DIAGNOSTICS'),
          _diagnosticRow('MTU Size', '512 bytes'),
          _diagnosticRow('Packet Loss', '0.2%'),
          _diagnosticRow('Mesh Protocol', 'LoRa-Compatible v2.1'),
          const Divider(),
          _buildSectionHeader('OFFLINE MAP CACHE'),
          ListTile(
            title: const Text('Local Tile Storage'),
            subtitle: Text('Current cache usage: $_cacheSize'),
            trailing: TextButton(
              onPressed: _clearMapCache,
              child: const Text('CLEAR', style: TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.bold)),
            ),
          ),
          const Divider(),
          _buildSectionHeader('POWER MANAGEMENT'),
          SwitchListTile(
            title: const Text('FORCE EMERGENCY MODE', style: TextStyle(color: Color(0xFFFF3344), fontWeight: FontWeight.bold)),
            subtitle: const Text('Pure black UI, reduced scan rate, disabled non-essential telemetry.'),
            value: _emergencyMode,
            onChanged: _toggleEmergencyMode,
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('TESTING'),
          ElevatedButton.icon(
            onPressed: () {
              sl<MeshEngine>().stop();
              sl<MeshEngine>().start();
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mesh engine restarted.')));
            },
            icon: const Icon(Icons.refresh),
            label: const Text('RESTART MESH ENGINE'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.white10),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () => sl<MeshService>().simulateInboundSOS(),
            icon: const Icon(Icons.bug_report),
            label: const Text('SIMULATE INBOUND SOS ALERT'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.white10),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
    );
  }

  Widget _diagnosticRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label, style: const TextStyle(color: Colors.white70)), Text(value, style: const TextStyle(fontWeight: FontWeight.bold))],
      ),
    );
  }
}