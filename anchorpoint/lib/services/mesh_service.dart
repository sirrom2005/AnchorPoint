import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../mesh_node.dart';
import 'alert_service.dart';
import 'mesh_engine.dart';
import 'encryption_service.dart';
import 'storage_service.dart';
import 'service_locator.dart';

enum MeshStatus { initializing, scanning, error, bluetoothOff }

class BroadcastMessage {
  final String nodeId;
  final String content;
  final DateTime timestamp;
  final double signalStrength;
  final bool isUrgent;

  BroadcastMessage({
    required this.nodeId,
    required this.content,
    required this.timestamp,
    required this.signalStrength,
    this.isUrgent = false,
  });
}

class VolunteerRequest {
  final String nodeId;
  final String type;
  final String distance;
  final String message;
  final String urgency;
  final DateTime timestamp;

  VolunteerRequest({
    required this.nodeId,
    required this.type,
    required this.distance,
    required this.message,
    required this.urgency,
    required this.timestamp,
  });
}

class MeshService with ChangeNotifier {
  final AlertService _alertService = sl<AlertService>();
  final MeshEngine _engine = sl<MeshEngine>();
  final EncryptionService _encryptionService = sl<EncryptionService>();
  final StorageService _storageService = sl<StorageService>();

  MeshStatus _status = MeshStatus.initializing;
  MeshStatus get status => _status;

  static const double centerLat = 17.9712;
  static const double centerLon = -76.7928;

  List<MeshNode> _discoveredNodes = [];
  final StreamController<MeshPacket> _messageStream = StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get incomingMessages => _messageStream.stream;

  MeshService() {
    _initEngine();
  }

  void _initEngine() async {
    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.on) {
        if (_status != MeshStatus.error) {
          _status = MeshStatus.scanning;
        }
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

    _engine.inboundPackets.listen((packet) async {
      final myProfile = await _storageService.getProfile();
      final myName = myProfile['name'] ?? 'Unknown';

      // Accept if for me, for all, or generic TARGET tag
      if (packet.recipientId == myName || packet.recipientId == 'ALL' || packet.recipientId == 'TARGET') {
        _processInboundPacket(packet);
      }
    });
  }

  void _processInboundPacket(MeshPacket packet) async {
    if (packet.type == 'CHAT') {
      _messageStream.add(packet);
    } else if (packet.type == 'SOS') {
      _alertService.triggerSOSAlert({
        'nodeId': packet.senderId,
        'category': 'MESH BROADCAST',
        'message': await _encryptionService.decryptMessage(packet.payload),
        'timestamp': DateTime.now().toIso8601String(),
      });
    }
  }

  Future<void> sendChatMessage(String targetRemoteId, String text) async {
    // Encrypt for the specific name, but deliver to the physical ID
    final nodes = currentNodes;
    final targetNode = nodes.firstWhere((n) => n.remoteId == targetRemoteId);
    
    final ciphertext = await _encryptionService.encryptMessage(text, nodeId: targetNode.id);
    await _engine.broadcastPacket(targetRemoteId, ciphertext, 'CHAT');
  }

  List<MeshNode> get currentNodes => _discoveredNodes;

  List<BroadcastMessage> getRecentBroadcasts() => [];
  List<VolunteerRequest> getActiveRequests() => [];

  List<MeshNode> searchResources(String query) {
    if (query.isEmpty) return [];
    return currentNodes.where((node) {
      return node.resources.any((r) => r.contains(query.toUpperCase()));
    }).toList();
  }

  void simulateInboundSOS() {
    _alertService.triggerSOSAlert({
      'nodeId': 'Node #07',
      'category': 'MEDICAL',
      'distance': '520m',
      'message': 'SEVERE BLOOD LOSS - SECTOR 4 BRIDGE',
      'timestamp': DateTime.now().toIso8601String(),
    });
  }
}