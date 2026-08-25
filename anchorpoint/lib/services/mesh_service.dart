import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../mesh_node.dart';
import 'alert_service.dart';
import 'mesh_engine.dart';
import 'storage_service.dart';
import 'service_locator.dart';

enum MeshStatus { initializing, scanning, error, bluetoothOff }

class MeshService with ChangeNotifier {
  final AlertService _alertService = sl<AlertService>();
  final MeshEngine _engine = sl<MeshEngine>();
  final StorageService _storageService = sl<StorageService>();

  MeshStatus _status = MeshStatus.initializing;
  MeshStatus get status => _status;

  static const double centerLat = 17.9712;
  static const double centerLon = -76.7928;

  List<MeshNode> _discoveredNodes = [];
  final List<Map<String, dynamic>> _recentBroadcasts = [];
  bool _isSOSActive = false;
  bool get isSOSActive => _isSOSActive;

  final StreamController<MeshPacket> _messageStream = StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get incomingMessages => _messageStream.stream;

  MeshService() {
    _initEngine();
  }

  void _initEngine() async {
    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.on) {
        if (_status != MeshStatus.error) _status = MeshStatus.scanning;
      } else {
        _status = MeshStatus.bluetoothOff;
      }
      notifyListeners();
    });

    try {
      await _engine.start();
    } catch (e) {
      if (Platform.isAndroid) {
        _status = MeshStatus.error;
      } else {
        _status = MeshStatus.scanning;
      }
      notifyListeners();
    }
    
    _engine.discoveredNodes.listen((nodes) {
      _discoveredNodes = nodes;
      notifyListeners();
    });

    _engine.inboundPackets.listen((packet) {
      _processInboundPacket(packet);
    });
  }

  void _processInboundPacket(MeshPacket packet) async {
    final myProfile = await _storageService.getProfile();
    final myName = myProfile['name'] ?? 'Unknown';

    // Ignore packets from self
    if (packet.senderId == myName) return;

    debugPrint('MeshService: Processing ${packet.type} from ${packet.senderId}');
    
    if (packet.type == 'CHAT' || packet.type == 'ACK') {
      _messageStream.add(packet);
    } else if (packet.type == 'SOS') {
      final existing = _recentBroadcasts.any((b) => 
        b['nodeId'] == packet.senderId && 
        b['content'] == packet.payload);
      
      if (!existing) {
        final data = {
          'nodeId': packet.senderId,
          'category': 'MESH SOS',
          'content': packet.payload,
          'timestamp': DateTime.now(),
          'isUrgent': true,
        };
        
        _recentBroadcasts.insert(0, data);
        notifyListeners();

        _alertService.triggerSOSAlert({
          'nodeId': packet.senderId,
          'category': 'MESH SOS',
          'message': packet.payload,
          'timestamp': DateTime.now().toIso8601String(),
        });
      }
    } else if (packet.type == 'RESOURCE') {
      final existing = _recentBroadcasts.any((b) => 
        b['nodeId'] == packet.senderId && 
        b['content'] == packet.payload);

      if (!existing) {
        final data = {
          'nodeId': packet.senderId,
          'content': packet.payload,
          'timestamp': DateTime.now(),
          'isUrgent': false,
        };
        _recentBroadcasts.insert(0, data);
        notifyListeners();
      }
    }
  }

  Future<bool> sendChatMessage(String targetRemoteId, String targetNodeName, String text) async {
    return await _engine.sendDirectPacket(targetRemoteId, text, 'CHAT');
  }

  Future<void> broadcastSOS(Map<String, dynamic> data) async {
    _isSOSActive = true;
    notifyListeners();

    _alertService.triggerSOSAlert({
      'nodeId': 'YOU',
      'category': data['category'],
      'message': data['notes'],
      'timestamp': DateTime.now().toIso8601String(),
    });

    final payload = '${data['category']}: ${data['notes']}';
    await _engine.broadcastPacket('ALL', payload, 'SOS');
  }

  Future<void> resolveSOS() async {
    _isSOSActive = false;
    // Note: In 24h store mode, we don't 'unsend', but we stop showing local UI
    notifyListeners();
  }

  Future<void> broadcastResource(Map<String, dynamic> data) async {
    final payload = 'HAS ${data['type']}: ${data['details']}';
    await _engine.broadcastPacket('ALL', payload, 'RESOURCE');
  }

  List<MeshNode> get currentNodes => _discoveredNodes;
  List<Map<String, dynamic>> getRecentBroadcasts() => _recentBroadcasts;
  List<Map<String, dynamic>> getActiveRequests() => [];

  List<MeshNode> searchResources(String query) {
    if (query.isEmpty) return [];
    return currentNodes.where((node) {
      return node.resources.any((r) => r.contains(query.toUpperCase()));
    }).toList();
  }

  void simulateInboundSOS() {
    _alertService.triggerSOSAlert({
      'nodeId': 'Demo Node',
      'category': 'MEDICAL',
      'message': 'SIMULATED EMERGENCY SIGNAL',
      'timestamp': DateTime.now().toIso8601String(),
    });
  }
}