import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  static const String _statusKey = 'volunteer_status';
  static const String _emergencyKey = 'emergency_mode';
  static const String _bleKey = 'ble_enabled';
  static const String _wifiKey = 'wifi_enabled';
  static const String _txPowerKey = 'tx_power';
  static const String _profileNameKey = 'user_name';
  static const String _profileRoleKey = 'user_role';
  static const String _broadcastFile = 'mesh_broadcasts.json';
  static const String _sosFile = 'sos_history.json';
  static const String _resourcesFile = 'posted_resources.json';
  static const String _chatFile = 'chat_history.json';

  // Volunteer Status
  Future<bool> getVolunteerStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_statusKey) ?? true;
  }

  Future<void> setVolunteerStatus(bool status) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_statusKey, status);
  }

  // Hardware Toggles
  Future<bool> getBleEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_bleKey) ?? true;
  }

  Future<void> setBleEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_bleKey, enabled);
  }

  Future<bool> getWifiEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_wifiKey) ?? false;
  }

  Future<void> setWifiEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_wifiKey, enabled);
  }

  Future<double> getTxPower() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_txPowerKey) ?? 0.7;
  }

  Future<void> setTxPower(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_txPowerKey, value);
  }

  // Emergency Mode
  Future<bool> getEmergencyMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_emergencyKey) ?? false;
  }

  Future<void> setEmergencyMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_emergencyKey, enabled);
  }

  // User Profile
  Future<Map<String, String>> getProfile() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'name': prefs.getString(_profileNameKey) ?? 'Rohan Morris',
      'role': prefs.getString(_profileRoleKey) ?? 'GENERAL VOLUNTEER',
    };
  }

  Future<void> saveProfile(String name, String role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileNameKey, name);
    await prefs.setString(_profileRoleKey, role);
  }

  // Mesh Broadcasts (Store for 24h)
  Future<void> saveMeshBroadcast(Map<String, dynamic> packet) async {
    final broadcasts = await _loadList(_broadcastFile);
    // Add unique ID if not present
    final id = packet['id'] ?? DateTime.now().millisecondsSinceEpoch.toString();
    broadcasts.add({
      ...packet,
      'id': id,
      'stored_at': DateTime.now().toIso8601String(),
    });
    await _saveList(_broadcastFile, broadcasts);
  }

  Future<List<dynamic>> getMeshBroadcasts() async {
    final broadcasts = await _loadList(_broadcastFile);
    final now = DateTime.now();
    final valid = broadcasts.where((b) {
      final storedAt = DateTime.tryParse(b['stored_at'] ?? '') ?? now;
      return now.difference(storedAt).inHours < 24;
    }).toList();
    
    if (valid.length != broadcasts.length) {
      await _saveList(_broadcastFile, valid);
    }
    return valid;
  }

  // Generic List Storage
  Future<void> _saveList(String fileName, List<dynamic> list) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/$fileName');
    await file.writeAsString(jsonEncode(list));
  }

  Future<List<dynamic>> _loadList(String fileName) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/$fileName');
      if (await file.exists()) {
        final content = await file.readAsString();
        return jsonDecode(content) as List<dynamic>;
      }
    } catch (e) {
      // Error loading list
    }
    return [];
  }

  // SOS History
  Future<void> saveSOSRequest(Map<String, dynamic> request) async {
    final history = await _loadList(_sosFile);
    history.insert(0, {...request, 'timestamp': DateTime.now().toIso8601String()});
    await _saveList(_sosFile, history);
  }

  Future<List<dynamic>> getSOSHistory() async {
    final history = await _loadList(_sosFile);
    return _filterExpired(history);
  }

  // Posted Resources
  Future<void> saveResource(Map<String, dynamic> resource) async {
    final resources = await _loadList(_resourcesFile);
    resources.insert(0, {...resource, 'timestamp': DateTime.now().toIso8601String()});
    await _saveList(_resourcesFile, resources);
  }

  Future<List<dynamic>> getPostedResources() async {
    final resources = await _loadList(_resourcesFile);
    return _filterExpired(resources);
  }

  // Chat History
  Future<void> saveChatMessage(String nodeId, Map<String, dynamic> message) async {
    final history = await getChatHistory(nodeId);
    history.add(message);
    await saveChatThread(nodeId, history);
  }

  Future<void> saveChatThread(String nodeId, List<dynamic> thread) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/$_chatFile');
    Map<String, dynamic> allHistory = {};
    
    if (await file.exists()) {
      final content = await file.readAsString();
      allHistory = jsonDecode(content) as Map<String, dynamic>;
    }

    allHistory[nodeId] = thread;
    await file.writeAsString(jsonEncode(allHistory));
  }

  Future<List<dynamic>> getChatHistory(String nodeId) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/$_chatFile');
    
    if (await file.exists()) {
      final content = await file.readAsString();
      final allHistory = jsonDecode(content) as Map<String, dynamic>;
      return (allHistory[nodeId] as List<dynamic>?) ?? [];
    }
    
    return [];
  }

  Future<void> clearChatHistory(String nodeId) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/$_chatFile');
    
    if (await file.exists()) {
      final content = await file.readAsString();
      final allHistory = jsonDecode(content) as Map<String, dynamic>;
      allHistory.remove(nodeId);
      await file.writeAsString(jsonEncode(allHistory));
    }
  }

  List<dynamic> _filterExpired(List<dynamic> list) {
    final now = DateTime.now();
    return list.where((item) {
      final tsStr = item['timestamp'] as String?;
      if (tsStr == null) return true;
      try {
        final ts = DateTime.parse(tsStr);
        return now.difference(ts).inHours < 24;
      } catch (_) {
        return true;
      }
    }).toList();
  }

  // Helper for background access
  Future<String> getDocumentsPath() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }
}