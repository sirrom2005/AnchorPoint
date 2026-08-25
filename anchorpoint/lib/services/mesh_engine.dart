import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_ble_peripheral/flutter_ble_peripheral.dart';
import 'package:permission_handler/permission_handler.dart';
import '../mesh_node.dart';
import 'storage_service.dart';
import 'service_locator.dart';

class MeshPacket {
  final String senderId;
  final String recipientId;
  final String payload; // Ciphertext
  final String type; // 'CHAT' or 'SOS'
  final int sequence;

  MeshPacket({
    required this.senderId,
    required this.recipientId,
    required this.payload,
    required this.type,
    required this.sequence,
  });

  Map<String, dynamic> toJson() => {
    's': senderId,
    'r': recipientId,
    'p': payload,
    't': type,
    'n': sequence,
  };

  factory MeshPacket.fromJson(Map<String, dynamic> json) => MeshPacket(
    senderId: json['s'],
    recipientId: json['r'],
    payload: json['p'],
    type: json['t'],
    sequence: json['n'],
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

  static const String meshServiceUuid = '56d95393-277d-411a-85b9-9749176378e0';

  Future<void> start() async {
    debugPrint('MeshEngine: Starting hardware engine...');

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
    _adapterSubscription = FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.on) {
        _initHardware();
      }
    });

    if (await FlutterBluePlus.adapterState.first == BluetoothAdapterState.on) {
      _initHardware();
    }
  }

  void _initHardware() async {
    await _startAdvertising();

    _scanSubscription?.cancel();
    _scanSubscription = FlutterBluePlus.scanResults.listen((results) {
      for (ScanResult r in results) {
        final name = r.device.platformName;
        final advName = r.advertisementData.advName;
        final serviceUuids = r.advertisementData.serviceUuids;
        final serviceData = r.advertisementData.serviceData[Guid(meshServiceUuid)];

        bool isAnchor = serviceUuids.contains(Guid(meshServiceUuid)) || 
                       serviceData != null ||
                       name.toLowerCase().contains('anchor') || 
                       advName.toLowerCase().contains('anchor');

        if (isAnchor) {
          _upsertNode(r);

          if (serviceData != null) {
            _handleInboundData(Uint8List.fromList(serviceData));
          }
        }
      }
    });

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 60),
        androidUsesFineLocation: true,
      );
    } catch (e) {
      debugPrint('MeshEngine: Scan failed: $e');
    }

    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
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

  Future<void> _startAdvertising({MeshPacket? packet}) async {
    final profile = await sl<StorageService>().getProfile();
    final userName = profile['name'] ?? 'Rohan Morris';

    Uint8List? data;
    if (packet != null) {
      try {
        final jsonStr = jsonEncode(packet.toJson());
        data = Uint8List.fromList(utf8.encode(jsonStr));
      } catch (e) {
        debugPrint('MeshEngine: Failed to encode packet: $e');
      }
    }

    final AdvertiseData advertiseData = AdvertiseData(
      serviceUuid: meshServiceUuid,
      localName: 'Anchor-$userName',
      serviceData: data,
    );

    try {
      final peripheral = FlutterBlePeripheral();
      if (await peripheral.isSupported) {
        await peripheral.stop();
        await peripheral.start(advertiseData: advertiseData);
        debugPrint('MeshEngine: Advertising identity/packet.');
      }
    } catch (e) {
      debugPrint('MeshEngine: Advertising failed: $e');
    }
  }

  void _handleInboundData(Uint8List rawData) {
    try {
      final jsonStr = utf8.decode(rawData);
      final packet = MeshPacket.fromJson(jsonDecode(jsonStr));
      _packetController.add(packet);
    } catch (e) {
      // Identity data
    }
  }

  Future<void> broadcastPacket(String targetRemoteId, String ciphertext, String type) async {
    final profile = await sl<StorageService>().getProfile();
    final senderId = profile['name'] ?? 'Unknown';

    final packet = MeshPacket(
      senderId: senderId,
      recipientId: 'ALL',
      payload: ciphertext,
      type: type,
      sequence: _sequenceNumber++,
    );

    await _startAdvertising(packet: packet);
    
    Future.delayed(const Duration(seconds: 10), () {
      _startAdvertising();
    });
  }

  void _upsertNode(ScanResult result) {
    final id = result.device.remoteId.str;
    _lastSeen[id] = DateTime.now();

    String rawName = result.device.platformName.isNotEmpty 
        ? result.device.platformName 
        : result.advertisementData.advName;
    
    String cleanName = rawName.replaceAll('Anchor-', '').trim();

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
  }

  double _calculateDistance(int rssi) {
    return math.pow(10, (-59 - rssi) / 20).toDouble();
  }

  void stop() {
    FlutterBluePlus.stopScan();
    FlutterBlePeripheral().stop();
    _scanSubscription?.cancel();
    _adapterSubscription?.cancel();
    _cleanupTimer?.cancel();
  }
}