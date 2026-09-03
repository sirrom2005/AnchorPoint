import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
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
  String _deviceId = '...';
  int _cachedBroadcasts = 0;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final ble = await _storageService.getBleEnabled();
    final wifi = await _storageService.getWifiEnabled();
    final mode = await _storageService.getEmergencyMode();
    final power = await _storageService.getTxPower();
    final deviceId = await _storageService.getDeviceId();
    final broadcasts = await _storageService.getMeshBroadcasts();
    final size = await _mapService.getCacheSize();

    if (!mounted) return;
    setState(() {
      _bleEnabled = ble;
      _wifiEnabled = wifi;
      _emergencyMode = mode;
      _txPower = power;
      _deviceId = deviceId;
      _cachedBroadcasts = broadcasts.length;
      _cacheSize = size;
    });
  }

  Future<void> _toggleBle(bool val) async {
    setState(() => _bleEnabled = val);
    await _storageService.setBleEnabled(val);

    if (!val && !_wifiEnabled) {
      sl<MeshEngine>().stop();
      return;
    }
    await _restartEngine();
  }

  Future<void> _toggleWifi(bool val) async {
    setState(() => _wifiEnabled = val);
    await _storageService.setWifiEnabled(val);
    if (!val && !_bleEnabled) {
      sl<MeshEngine>().stop();
      return;
    }
    await _restartEngine();
  }

  Future<void> _updatePower(double val) async {
    setState(() => _txPower = val);
    await _storageService.setTxPower(val);
  }

  Future<void> _toggleEmergencyMode(bool val) async {
    setState(() => _emergencyMode = val);
    await _storageService.setEmergencyMode(val);
    if (!mounted) return;
    _notify('Emergency mode ${val ? "enabled" : "disabled"}.');
  }

  Future<void> _clearMapCache() async {
    await _mapService.clearCache();
    final size = await _mapService.getCacheSize();
    if (!mounted) return;
    setState(() => _cacheSize = size);
    _notify('Map cache cleared.');
  }

  Future<void> _restartEngine() async {
    final engine = sl<MeshEngine>();
    engine.stop();
    try {
      await engine.start();
      if (!mounted) return;
      _notify('Mesh engine restarted.');
    } catch (e) {
      if (!mounted) return;
      _notify('Mesh engine could not restart: $e');
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final meshService = context.watch<MeshService>();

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
            title: const Text('Wi-Fi Direct / Local Network'),
            subtitle: const Text(
              'Android Wi-Fi Direct and iOS Bonjour. Higher throughput when peers share a LAN or Direct group.',
            ),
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
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'BLE range depends on hardware and obstructions; expect tens of '
              'metres indoors and up to a few hundred in the open.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
          const SizedBox(height: 30),
          _buildSectionHeader('DIAGNOSTICS'),
          // Live values; these rows used to display fixed placeholder figures.
          _diagnosticRow('My Mesh ID', _deviceId),
          _diagnosticRow('Peers In Range', '${meshService.currentNodes.length}'),
          _diagnosticRow('Cached Broadcasts', '$_cachedBroadcasts'),
          _diagnosticRow('Radio Status', _statusLabel(meshService.status)),
          const Divider(),
          _buildSectionHeader('OFFLINE MAP CACHE'),
          ListTile(
            title: const Text('Local Tile Storage'),
            subtitle: Text('Current cache usage: $_cacheSize'),
            trailing: TextButton(
              onPressed: _clearMapCache,
              child: const Text('CLEAR',
                  style: TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ),
          ),
          const Divider(),
          _buildSectionHeader('POWER MANAGEMENT'),
          SwitchListTile(
            title: const Text('FORCE EMERGENCY MODE',
                style: TextStyle(
                    color: Color(0xFFFF3344), fontWeight: FontWeight.bold)),
            subtitle: const Text(
                'Pure black UI, reduced radar refresh, minimal telemetry.'),
            value: _emergencyMode,
            onChanged: _toggleEmergencyMode,
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('TESTING'),
          ElevatedButton.icon(
            onPressed: _restartEngine,
            icon: const Icon(Icons.refresh),
            label: const Text('RESTART MESH ENGINE'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.white10),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: meshService.simulateInboundSOS,
            icon: const Icon(Icons.bug_report),
            label: const Text('SIMULATE INBOUND SOS ALERT'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.white10),
          ),
        ],
      ),
    );
  }

  String _statusLabel(MeshStatus status) {
    switch (status) {
      case MeshStatus.scanning:
        return 'Scanning';
      case MeshStatus.bluetoothOff:
        return 'Bluetooth off';
      case MeshStatus.error:
        return 'Permissions denied';
      case MeshStatus.initializing:
        return 'Starting';
    }
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(title,
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey)),
    );
  }

  Widget _diagnosticRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
