import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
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
  static const String _deviceIdKey = 'device_id';
  static const String _sosActiveKey = 'sos_active';
  static const String _broadcastFile = 'mesh_broadcasts.json';
  static const String _sosFile = 'sos_history.json';
  static const String _resourcesFile = 'posted_resources.json';
  static const String _chatFile = 'chat_history.json';

  static const Duration retention = Duration(hours: 24);
  static const int _maxStoredBroadcasts = 500;

  /// Serializes read-modify-write cycles so concurrent callers cannot clobber
  /// each other's appends.
  Future<void> _writeLock = Future.value();

  String? _cachedDeviceId;

  /// Stable, randomly generated identifier for this installation. Used as the
  /// mesh-level sender identity so peers are not distinguished by a display
  /// name they can change or duplicate.
  Future<String> getDeviceId() async {
    if (_cachedDeviceId != null) return _cachedDeviceId!;

    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdKey);
    if (id == null || id.isEmpty) {
      id = _generateDeviceId();
      await prefs.setString(_deviceIdKey, id);
    }
    _cachedDeviceId = id;
    return id;
  }

  String _generateDeviceId() {
    const alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
    final random = Random.secure();
    return List.generate(6, (_) => alphabet[random.nextInt(alphabet.length)]).join();
  }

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

  /// Survives restarts so a user who force-quits mid-emergency still sees the
  /// "resolve" affordance when they reopen the app.
  Future<bool> getSOSActive() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_sosActiveKey) ?? false;
  }

  Future<void> setSOSActive(bool active) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_sosActiveKey, active);
  }

  // User Profile
  Future<Map<String, String>> getProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final deviceId = await getDeviceId();
    return {
      'name': prefs.getString(_profileNameKey) ?? 'Anchor $deviceId',
      'role': prefs.getString(_profileRoleKey) ?? 'GENERAL VOLUNTEER',
    };
  }

  Future<void> saveProfile(String name, String role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileNameKey, name.trim());
    await prefs.setString(_profileRoleKey, role);
  }

  // Mesh Broadcasts (store-and-forward cache)

  /// Inserts or updates a broadcast keyed on its packet id, so a packet that
  /// reaches us over several paths is stored once.
  Future<void> saveMeshBroadcast(Map<String, dynamic> packet) async {
    await _guarded(() async {
      final broadcasts = await _loadList(_broadcastFile);
      final id = (packet['id'] as String?) ?? _generateDeviceId();
      final existing = broadcasts.indexWhere((b) => b['id'] == id);

      final entry = <String, dynamic>{
        ...packet,
        'id': id,
        'stored_at': (existing >= 0
                ? broadcasts[existing]['stored_at'] as String?
                : null) ??
            DateTime.now().toIso8601String(),
      };

      if (existing >= 0) {
        broadcasts[existing] = entry;
      } else {
        broadcasts.insert(0, entry);
      }

      await _saveList(_broadcastFile, _prune(broadcasts, 'stored_at'));
    });
  }

  Future<List<Map<String, dynamic>>> getMeshBroadcasts() async {
    final broadcasts = await _loadList(_broadcastFile);
    final valid = _prune(broadcasts, 'stored_at');
    if (valid.length != broadcasts.length) {
      await _guarded(() => _saveList(_broadcastFile, valid));
    }
    return valid;
  }

  // SOS History
  Future<void> saveSOSRequest(Map<String, dynamic> request) async {
    await _guarded(() async {
      final history = await _loadList(_sosFile);
      history.insert(0, {...request, 'timestamp': DateTime.now().toIso8601String()});
      await _saveList(_sosFile, _prune(history, 'timestamp'));
    });
  }

  Future<List<Map<String, dynamic>>> getSOSHistory() async {
    return _prune(await _loadList(_sosFile), 'timestamp');
  }

  // Posted Resources
  Future<void> saveResource(Map<String, dynamic> resource) async {
    await _guarded(() async {
      final resources = await _loadList(_resourcesFile);
      resources.insert(0, {...resource, 'timestamp': DateTime.now().toIso8601String()});
      await _saveList(_resourcesFile, _prune(resources, 'timestamp'));
    });
  }

  Future<List<Map<String, dynamic>>> getPostedResources() async {
    return _prune(await _loadList(_resourcesFile), 'timestamp');
  }

  // Chat History
  Future<void> saveChatMessage(String threadId, Map<String, dynamic> message) async {
    await _guarded(() async {
      final all = await _loadChatMap();
      final thread = List<Map<String, dynamic>>.from(
        (all[threadId] as List<dynamic>? ?? const []).map(_asMap),
      );
      final packetId = message['packetId'];
      if (packetId != null &&
          thread.any((m) => m['packetId'] == packetId)) {
        return;
      }
      thread.add(message);
      all[threadId] = thread;
      await _saveChatMap(all);
    });
  }

  Future<void> saveChatThread(String threadId, List<Map<String, dynamic>> thread) async {
    await _guarded(() async {
      final all = await _loadChatMap();
      all[threadId] = thread;
      await _saveChatMap(all);
    });
  }

  Future<List<Map<String, dynamic>>> getChatHistory(String threadId) async {
    final all = await _loadChatMap();
    final thread = all[threadId] as List<dynamic>?;
    if (thread == null) return [];
    return thread.map(_asMap).toList();
  }

  Future<void> markChatAck(String threadId, int sequence, String status) async {
    await _guarded(() async {
      final all = await _loadChatMap();
      final thread = List<Map<String, dynamic>>.from(
        (all[threadId] as List<dynamic>? ?? const []).map(_asMap),
      );
      var changed = false;
      for (final message in thread) {
        if (message['sequence'] == sequence) {
          message['status'] = status;
          changed = true;
        }
      }
      if (!changed) return;
      all[threadId] = thread;
      await _saveChatMap(all);
    });
  }

  Future<void> clearChatHistory(String threadId) async {
    await _guarded(() async {
      final all = await _loadChatMap();
      all.remove(threadId);
      await _saveChatMap(all);
    });
  }

  Future<Map<String, dynamic>> _loadChatMap() async {
    try {
      final file = await _fileFor(_chatFile);
      if (!await file.exists()) return {};
      final content = await file.readAsString();
      if (content.trim().isEmpty) return {};
      return Map<String, dynamic>.from(jsonDecode(content) as Map);
    } catch (e) {
      debugPrint('StorageService: unreadable chat history ($e); starting fresh');
      return {};
    }
  }

  Future<void> _saveChatMap(Map<String, dynamic> all) async {
    final file = await _fileFor(_chatFile);
    await file.writeAsString(jsonEncode(all), flush: true);
  }

  // Generic list storage

  Future<File> _fileFor(String fileName) async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$fileName');
  }

  Future<void> _saveList(String fileName, List<Map<String, dynamic>> list) async {
    final file = await _fileFor(fileName);
    await file.writeAsString(jsonEncode(list), flush: true);
  }

  Future<List<Map<String, dynamic>>> _loadList(String fileName) async {
    try {
      final file = await _fileFor(fileName);
      if (!await file.exists()) return [];
      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];
      final decoded = jsonDecode(content);
      if (decoded is! List) return [];
      return decoded.map(_asMap).toList();
    } catch (e) {
      debugPrint('StorageService: unreadable $fileName ($e); starting fresh');
      return [];
    }
  }

  static Map<String, dynamic> _asMap(dynamic value) =>
      Map<String, dynamic>.from(value as Map);

  /// Drops entries older than [retention] and caps total size so a long-lived
  /// install cannot grow the cache without bound.
  List<Map<String, dynamic>> _prune(List<Map<String, dynamic>> list, String timestampKey) {
    final now = DateTime.now();
    final valid = list.where((item) {
      final raw = item[timestampKey] as String?;
      if (raw == null) return true;
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) return true;
      return now.difference(parsed) < retention;
    }).toList();

    if (valid.length <= _maxStoredBroadcasts) return valid;
    return valid.sublist(0, _maxStoredBroadcasts);
  }

  Future<void> _guarded(Future<void> Function() action) {
    final next = _writeLock.then((_) => action()).catchError((Object e) {
      debugPrint('StorageService: write failed: $e');
    });
    _writeLock = next;
    return next;
  }

  Future<String> getDocumentsPath() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }
}
