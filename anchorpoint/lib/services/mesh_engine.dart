import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:permission_handler/permission_handler.dart';
import '../mesh_node.dart';
import 'storage_service.dart';
import 'service_locator.dart';

class MeshPacket {
  final String id; // Unique ID for storage tracking
  final String senderId;
  final String payload;
  final String type;
  final int sequence;

  MeshPacket({
    String? id,
    required this.senderId,
    required this.payload,
    required this.type,
    required this.sequence,
  }) : id = id ?? '${senderId}_${DateTime.now().millisecondsSinceEpoch}';

  Map<String, dynamic> toJson() => {
    'id': id,
    's': senderId,
    'p': payload,
    't': type,
    'n': sequence,
  };

  factory MeshPacket.fromJson(Map<String, dynamic> json) => MeshPacket(
    id: json['id'],
    senderId: json['s'] ?? 'Unknown',
    payload: json['p'] ?? '',
    type: json['t'] ?? 'CHAT',
    sequence: json['n'] ?? 0,
  );
}

class MeshEngine {
  static final MeshEngine _instance = MeshEngine._internal();
  factory MeshEngine() => _instance;
  MeshEngine._internal();

  final StreamController<List<MeshNode>> _nodeController = StreamController<List<MeshNode>>.broadcast();
  Stream<List<MeshNode>> get discoveredNodes => _nodeController.stream;

  final StreamController<MeshPacket> _packetController = StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get inboundPackets => _packetController.stream;

  final Map<String, MeshNode> _activeNodes = {};
  final Map<String, DateTime> _lastSeen = {};
  int _sequenceNumber = 0;
  Timer? _cleanupTimer;
  StreamSubscription? _scanSubscription;
  StreamSubscription? _adapterSubscription;

  // Track: broadcastId -> Set of nodePhysicalIds that received it from US
  final Map<String, Set<String>> _broadcastDeliveryLog = {};

  // Local cache of recent broadcast IDs for synchronous GATT read requests
  final List<String> _recentBroadcastIds = [];

  static const String meshServiceUuid = '56d95393-277d-411a-85b9-9749176378e0';
  static const String meshCharacteristicUuid = 'f78ebb0e-110a-4712-9721-e0c210d7a04a';

  Future<void> start() async {
    debugPrint('MeshEngine: Starting hardware layer...');

    final statuses = await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
      Permission.location,
    ].request();
    
    if (statuses.values.any((s) => s.isDenied || s.isPermanentlyDenied)) {
      if (Platform.isAndroid) return;
    }

    _adapterSubscription?.cancel();
    _adapterSubscription = fbp.FlutterBluePlus.adapterState.listen((state) {
      if (state == fbp.BluetoothAdapterState.on) {
        _initHardware();
      }
    });

    if (await fbp.FlutterBluePlus.adapterState.first == fbp.BluetoothAdapterState.on) {
      _initHardware();
    }
  }

  void _initHardware() async {
    debugPrint('MeshEngine: Initializing GATT Server and Scanner');
    
    // Warm up the ID cache
    final stored = await sl<StorageService>().getMeshBroadcasts();
    _recentBroadcastIds.clear();
    _recentBroadcastIds.addAll(stored.take(10).map((b) => b['id'] as String));

    await _setupGattServer();

    _scanSubscription?.cancel();
    _scanSubscription = fbp.FlutterBluePlus.scanResults.listen((results) {
      for (fbp.ScanResult r in results) {
        final serviceUuids = r.advertisementData.serviceUuids;
        final serviceData = r.advertisementData.serviceData[fbp.Guid(meshServiceUuid)];
        final manufacturerData = r.advertisementData.manufacturerData;
        
        bool isAnchor = serviceUuids.contains(fbp.Guid(meshServiceUuid)) || 
                       r.device.platformName.toLowerCase().contains('anchor') || 
                       r.advertisementData.advName.toLowerCase().contains('anchor');

        if (isAnchor) {
          _upsertNode(r);

          Uint8List? rawData;
          if (serviceData != null && serviceData.isNotEmpty) {
            rawData = Uint8List.fromList(serviceUuids.contains(fbp.Guid(meshServiceUuid)) ? serviceData : []);
            // Correct logic to get service data for our UUID
            final dataForUuid = r.advertisementData.serviceData[fbp.Guid(meshServiceUuid)];
            if (dataForUuid != null) rawData = Uint8List.fromList(dataForUuid);
          } else if (manufacturerData.isNotEmpty) {
            rawData = Uint8List.fromList(manufacturerData.values.first);
          }

          if (rawData != null) {
            _handleInboundData(rawData, r.device.remoteId.str);
          }
        }
      }
    });

    try {
      await fbp.FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 60),
        androidUsesFineLocation: true,
        withServices: [fbp.Guid(meshServiceUuid)],
      );
    } catch (_) {}

    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(const Duration(seconds: 20), (timer) {
      final now = DateTime.now();
      bool changed = false;
      _lastSeen.removeWhere((id, timestamp) {
        if (now.difference(timestamp).inSeconds > 60) {
          _activeNodes.remove(id);
          changed = true;
          return true;
        }
        return false;
      });
      if (changed) {
        _nodeController.add(_activeNodes.values.toList());
      }
    });
  }

  Future<void> _setupGattServer() async {
    try {
      await BlePeripheral.initialize();

      final characteristic = BleCharacteristic(
        uuid: meshCharacteristicUuid,
        properties: [
          CharacteristicProperties.read.index,
          CharacteristicProperties.write.index,
          CharacteristicProperties.notify.index,
        ],
        permissions: [
          AttributePermissions.readable.index,
          AttributePermissions.writeable.index,
        ],
      );

      final service = BleService(
        uuid: meshServiceUuid,
        primary: true,
        characteristics: [characteristic],
      );

      await BlePeripheral.addService(service);

      // PEER STATUS EXCHANGE: Synchronous callback providing the ID index
      BlePeripheral.setReadRequestCallback((deviceId, charUuid, offset, value) {
        final jsonStr = jsonEncode(_recentBroadcastIds);
        debugPrint('MeshEngine: Providing Peer Index (${_recentBroadcastIds.length} IDs)');
        return ReadRequestResult(value: Uint8List.fromList(utf8.encode(jsonStr)));
      });

      BlePeripheral.setWriteRequestCallback((deviceId, charUuid, offset, value) {
        debugPrint('MeshEngine: Inbound GATT Write from $deviceId');
        final targetChar = meshCharacteristicUuid.replaceAll('-', '').toLowerCase();
        final currentChar = charUuid.replaceAll('-', '').toLowerCase();

        if (currentChar == targetChar && value != null) {
          _handleInboundData(value, deviceId);
          return WriteRequestResult(status: 0);
        }
        return WriteRequestResult(status: 1);
      });

      await _startAdvertising();
    } catch (e) {
      debugPrint('MeshEngine: GATT Setup error: $e');
    }
  }

  Future<void> _startAdvertising() async {
    final profile = await sl<StorageService>().getProfile();
    final userName = profile['name'] ?? 'Unknown';

    try {
      await BlePeripheral.stopAdvertising();
      await BlePeripheral.startAdvertising(
        services: [meshServiceUuid],
        localName: 'Anchor-$userName',
      );
    } catch (_) {}
  }

  void _handleInboundData(Uint8List rawData, String fromDeviceId) async {
    try {
      final jsonStr = utf8.decode(rawData);
      final packet = MeshPacket.fromJson(jsonDecode(jsonStr));
      debugPrint('MeshEngine: Received ${packet.type} packet from ${packet.senderId}');
      
      _packetController.add(packet);

      if (packet.type == 'SOS' || packet.type == 'RESOURCE') {
        _broadcastDeliveryLog.putIfAbsent(packet.id, () => {}).add(fromDeviceId);
        
        // Update local store and sync ID cache
        await sl<StorageService>().saveMeshBroadcast(packet.toJson());
        if (!_recentBroadcastIds.contains(packet.id)) {
          _recentBroadcastIds.insert(0, packet.id);
          if (_recentBroadcastIds.length > 10) _recentBroadcastIds.removeLast();
        }
      }

      if (packet.type == 'CHAT') {
        _sendAck(fromDeviceId, packet.sequence);
      }
    } catch (_) {}
  }

  Future<void> _sendAck(String targetDeviceId, int sequence) async {
    final profile = await sl<StorageService>().getProfile();
    final senderId = profile['name'] ?? 'Unknown';

    final ackPacket = MeshPacket(
      senderId: senderId,
      payload: sequence.toString(),
      type: 'ACK',
      sequence: 0,
    );

    _deliverDirectly(targetDeviceId, ackPacket, isRetry: true);
  }

  Future<void> broadcastPacket(String targetId, String payload, String type) async {
    final profile = await sl<StorageService>().getProfile();
    final senderId = profile['name'] ?? 'Unknown';

    final packet = MeshPacket(
      senderId: senderId,
      payload: payload,
      type: type,
      sequence: _sequenceNumber++,
    );

    await sl<StorageService>().saveMeshBroadcast(packet.toJson());
    
    // Update local ID cache
    if (!_recentBroadcastIds.contains(packet.id)) {
      _recentBroadcastIds.insert(0, packet.id);
      if (_recentBroadcastIds.length > 10) _recentBroadcastIds.removeLast();
    }

    final nodes = _activeNodes.values.toList();
    for (var node in nodes) {
       _syncWithPeer(node.remoteId);
    }
  }

  Future<bool> sendDirectPacket(String targetRemoteId, String payload, String type) async {
    final profile = await sl<StorageService>().getProfile();
    final senderId = profile['name'] ?? 'Unknown';

    final packet = MeshPacket(
      senderId: senderId,
      payload: payload,
      type: type,
      sequence: _sequenceNumber++,
    );

    return await _deliverDirectly(targetRemoteId, packet);
  }

  Future<bool> _deliverDirectly(String remoteId, MeshPacket packet, {bool isRetry = false}) async {
    final rawPacket = Uint8List.fromList(utf8.encode(jsonEncode(packet.toJson())));
    final device = fbp.BluetoothDevice.fromId(remoteId);

    try {
      debugPrint('MeshEngine: Connecting to $remoteId...');
      await device.connect(timeout: const Duration(seconds: 8), autoConnect: false);
      
      if (Platform.isAndroid) {
        try { await device.requestMtu(512); } catch (_) {}
      }

      final services = await device.discoverServices().timeout(const Duration(seconds: 5));
      final meshService = services.where((s) => s.uuid == fbp.Guid(meshServiceUuid)).firstOrNull;
      if (meshService == null) throw Exception('No Mesh Service');

      final meshChar = meshService.characteristics.where((c) => c.uuid == fbp.Guid(meshCharacteristicUuid)).firstOrNull;
      if (meshChar == null) throw Exception('No Mesh Characteristic');

      await meshChar.write(rawPacket, withoutResponse: false);
      
      await Future.delayed(const Duration(milliseconds: 1500));
      await device.disconnect();
      return true;
    } catch (e) {
      debugPrint('MeshEngine: GATT Error: $e');
      try { await device.disconnect(); } catch (_) {}
      
      if (!isRetry) {
        await Future.delayed(const Duration(seconds: 2));
        return _deliverDirectly(remoteId, packet, isRetry: true);
      }
      return false;
    }
  }

  void _upsertNode(fbp.ScanResult result) {
    final id = result.device.remoteId.str;
    bool isNew = !_activeNodes.containsKey(id);
    _lastSeen[id] = DateTime.now();

    String rawName = result.device.platformName.isNotEmpty 
        ? result.device.platformName 
        : result.advertisementData.advName;
    
    String cleanName = rawName.replaceAll('Anchor-', '').replaceAll('SOS-', '').trim();

    _activeNodes[id] = MeshNode(
      id: cleanName.isNotEmpty ? cleanName : 'Node ${id.substring(0, 4)}',
      remoteId: id,
      distanceMeters: _calculateDistance(result.rssi),
      angleDegrees: (id.hashCode % 360).toDouble(),
      isDirect: true,
      hops: 1,
      latitude: 0,
      longitude: 0,
      resources: [],
    );

    _nodeController.add(_activeNodes.values.toList());

    if (isNew) {
      debugPrint('MeshEngine: New node $id discovered. Checking peer index...');
      _syncWithPeer(id);
    }
  }

  Future<void> _syncWithPeer(String remoteId) async {
    final device = fbp.BluetoothDevice.fromId(remoteId);
    
    try {
      await device.connect(timeout: const Duration(seconds: 8), autoConnect: false);
      final services = await device.discoverServices().timeout(const Duration(seconds: 5));
      final meshService = services.where((s) => s.uuid == fbp.Guid(meshServiceUuid)).firstOrNull;
      final meshChar = meshService?.characteristics.where((c) => c.uuid == fbp.Guid(meshCharacteristicUuid)).firstOrNull;

      if (meshChar == null) {
        await device.disconnect();
        return;
      }

      // 1. Ask Peer what they have
      final rawIndex = await meshChar.read().timeout(const Duration(seconds: 3));
      final peerIds = List<String>.from(jsonDecode(utf8.decode(rawIndex)));
      debugPrint('MeshEngine: Peer $remoteId already has ${peerIds.length} packets.');

      // 2. Compare with our 24h store
      final ourBroadcasts = await sl<StorageService>().getMeshBroadcasts();
      for (var b in ourBroadcasts) {
        final packet = MeshPacket.fromJson(b);
        
        if (!peerIds.contains(packet.id) && !(_broadcastDeliveryLog[packet.id]?.contains(remoteId) ?? false)) {
          debugPrint('MeshEngine: Peer missing packet ${packet.id}. Synchronizing...');
          final rawPacket = Uint8List.fromList(utf8.encode(jsonEncode(packet.toJson())));
          await meshChar.write(rawPacket, withoutResponse: false);
          _broadcastDeliveryLog.putIfAbsent(packet.id, () => {}).add(remoteId);
          await Future.delayed(const Duration(milliseconds: 500));
        }
      }

      await device.disconnect();
    } catch (e) {
      debugPrint('MeshEngine: Sync failed with $remoteId: $e');
      try { await device.disconnect(); } catch (_) {}
    }
  }

  double _calculateDistance(int rssi) {
    return math.pow(10, (-59 - rssi) / 20).toDouble();
  }

  void stop() {
    fbp.FlutterBluePlus.stopScan();
    BlePeripheral.stopAdvertising();
    _scanSubscription?.cancel();
    _adapterSubscription?.cancel();
    _cleanupTimer?.cancel();
  }
}