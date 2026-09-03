import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:permission_handler/permission_handler.dart';
import '../mesh_node.dart';
import 'encryption_service.dart';
import 'permission_coordinator.dart';
import 'storage_service.dart';
import 'service_locator.dart';

class MeshPacket {
  /// Globally unique id, used for store-and-forward deduplication.
  final String id;

  /// Stable mesh identity of the originator.
  final String senderId;

  /// Human-readable name of the originator. Presentation only.
  final String senderName;

  final String payload;
  final String type;
  final int sequence;

  /// Remaining relay budget. Decremented each time a device forwards the
  /// packet; at zero the packet is delivered locally but no longer relayed.
  final int ttl;

  /// Sender's X25519 public key, present only on encrypted direct traffic.
  final String? senderPublicKey;

  final bool encrypted;

  /// Transport address the packet arrived on. Not serialized; set on receipt so
  /// the UI can bind a message to the conversation it belongs to.
  final String? sourceRemoteId;

  /// False when [payload] is still ciphertext we could not open.
  final bool readable;

  static const int defaultTtl = 3;
  static const int maxPayloadLength = 512;

  MeshPacket({
    String? id,
    required this.senderId,
    required this.senderName,
    required this.payload,
    required this.type,
    required this.sequence,
    this.ttl = defaultTtl,
    this.senderPublicKey,
    this.encrypted = false,
    this.sourceRemoteId,
    this.readable = true,
  }) : id = id ?? _generateId(senderId, sequence);

  static int _counter = 0;

  static String _generateId(String senderId, int sequence) {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final salt = (_counter++ & 0xfff).toRadixString(36);
    return '$senderId-$now$salt';
  }

  MeshPacket copyWith({
    String? payload,
    int? ttl,
    String? sourceRemoteId,
    bool? readable,
    bool? encrypted,
  }) {
    return MeshPacket(
      id: id,
      senderId: senderId,
      senderName: senderName,
      payload: payload ?? this.payload,
      type: type,
      sequence: sequence,
      ttl: ttl ?? this.ttl,
      senderPublicKey: senderPublicKey,
      encrypted: encrypted ?? this.encrypted,
      sourceRemoteId: sourceRemoteId ?? this.sourceRemoteId,
      readable: readable ?? this.readable,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    's': senderId,
    'sn': senderName,
    'p': payload,
    't': type,
    'n': sequence,
    'ttl': ttl,
    if (encrypted) 'e': true,
    if (senderPublicKey != null) 'k': senderPublicKey,
  };

  factory MeshPacket.fromJson(Map<String, dynamic> json) {
    final senderId = (json['s'] as String?) ?? 'unknown';
    return MeshPacket(
      id: json['id'] as String?,
      senderId: senderId,
      senderName: (json['sn'] as String?) ?? senderId,
      payload: (json['p'] as String?) ?? '',
      type: (json['t'] as String?) ?? 'CHAT',
      sequence: (json['n'] as num?)?.toInt() ?? 0,
      ttl: (json['ttl'] as num?)?.toInt() ?? defaultTtl,
      senderPublicKey: json['k'] as String?,
      encrypted: json['e'] == true,
    );
  }

  bool get isBroadcast => type == 'SOS' || type == 'RESOURCE';
}

/// Outcome of a direct send, so callers can tell "delivered in the clear" from
/// "delivered encrypted" without guessing.
class SendOutcome {
  final bool delivered;
  final bool encrypted;
  const SendOutcome({required this.delivered, required this.encrypted});

  static const failed = SendOutcome(delivered: false, encrypted: false);
}

/// Identifies the peer a packet belongs to across both transports.
///
/// A BLE device does not present the same address in both directions: on iOS
/// the identifier we use to connect (CBPeripheral) differs from the one we are
/// given when that device writes to us (CBCentral). Matching on the stable mesh
/// id first keeps conversations intact; the transport address is the fallback
/// for peers we have not yet exchanged identities with.
bool packetBelongsToPeer(MeshPacket packet, MeshNode peer) {
  final stableId = peer.stableId;
  if (stableId != null && stableId.isNotEmpty) {
    return packet.senderId == stableId;
  }
  return packet.sourceRemoteId == peer.remoteId;
}

class MeshEngine {
  static final MeshEngine _instance = MeshEngine._internal();
  factory MeshEngine() => _instance;
  MeshEngine._internal();

  static const String meshServiceUuid = '56d95393-277d-411a-85b9-9749176378e0';
  static const String meshCharacteristicUuid = 'f78ebb0e-110a-4712-9721-e0c210d7a04a';

  /// Read-only characteristic exposing `{id, name, key}` so peers can learn our
  /// stable identity and public key before sending us anything.
  static const String meshIdentityCharacteristicUuid = '9c1a2f60-3d5b-4e77-9c2a-6f8b1d4e7a35';

  static const Duration _scanWindow = Duration(seconds: 25);
  static const Duration _scanCycle = Duration(seconds: 30);
  static const Duration _gossipInterval = Duration(seconds: 45);
  static const Duration _nodeExpiry = Duration(seconds: 90);
  static const Duration _gattOpTimeout = Duration(seconds: 25);
  static const Duration _seenPacketRetention = Duration(hours: 24);

  /// Bounds the size of the index we hand to peers on a GATT read.
  static const int _advertisedIndexSize = 60;
  static const int _maxPacketsPerSyncSession = 12;

  final StreamController<List<MeshNode>> _nodeController =
      StreamController<List<MeshNode>>.broadcast();
  Stream<List<MeshNode>> get discoveredNodes => _nodeController.stream;

  final StreamController<MeshPacket> _packetController =
      StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get inboundPackets => _packetController.stream;

  final Map<String, MeshNode> _activeNodes = {};
  final Map<String, DateTime> _lastSeen = {};

  /// Packet ids already processed, with the time we first saw them, so a packet
  /// arriving over several paths is surfaced once.
  final Map<String, DateTime> _seenPackets = {};

  /// broadcastId -> transport addresses we have already pushed it to.
  final Map<String, Set<String>> _deliveryLog = {};

  /// Recent broadcast ids offered to peers during gossip.
  final List<String> _recentBroadcastIds = [];

  /// Transport addresses with a sync already queued but not yet started.
  final Set<String> _pendingSyncs = {};

  int _sequenceNumber = 0;
  bool _gattReady = false;
  bool _hardwareStarting = false;
  bool _peripheralPoweredOn = false;
  bool _running = false;
  String? _deviceId;
  String? _publicKey;

  Timer? _cleanupTimer;
  Timer? _scanTimer;
  Timer? _gossipTimer;
  StreamSubscription? _scanSubscription;
  StreamSubscription? _adapterSubscription;

  /// Every GATT interaction runs through this chain. Both Android and iOS
  /// degrade badly under concurrent connect/discover/write cycles, and the
  /// previous fire-and-forget fan-out routinely produced dropped writes.
  Future<void> _gattQueue = Future.value();

  Future<void> start() async {
    if (_running) return;
    _running = true;
    debugPrint('MeshEngine: starting hardware layer');

    _deviceId = await sl<StorageService>().getDeviceId();
    _publicKey = await sl<EncryptionService>().publicKeyBase64();

    final statuses = await PermissionCoordinator.serialize(
      'mesh permissions',
      () => [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.bluetoothAdvertise,
        Permission.locationWhenInUse,
      ].request(),
      <Permission, PermissionStatus>{},
    );

    final denied = statuses.entries
        .where((e) => e.value.isDenied || e.value.isPermanentlyDenied)
        .map((e) => e.key)
        .toList();

    if (denied.isNotEmpty && Platform.isAndroid) {
      _running = false;
      throw StateError('Bluetooth permissions denied: ${denied.join(', ')}');
    }

    _adapterSubscription?.cancel();
    _adapterSubscription = fbp.FlutterBluePlus.adapterState.listen((state) {
      if (state == fbp.BluetoothAdapterState.on) {
        _initHardware();
      } else {
        _gattReady = false;
        _peripheralPoweredOn = false;
        _stopScanCycle();
      }
    });

    final current = await fbp.FlutterBluePlus.adapterState.first;
    if (current == fbp.BluetoothAdapterState.on) {
      unawaited(_initHardware());
    }
  }

  /// Volunteer "READY TO HELP" maps to BLE advertising. Scanning continues
  /// so inbound SOS is still heard while hidden.
  Future<void> setAdvertisingEnabled(bool enabled) async {
    if (!_running) return;
    if (enabled) {
      if (_gattReady) await _startAdvertising();
    } else {
      try {
        await BlePeripheral.stopAdvertising();
      } catch (e) {
        debugPrint('MeshEngine: stopAdvertising: $e');
      }
    }
  }

  Future<void> _initHardware() async {
    if (!_running || _hardwareStarting) return;
    _hardwareStarting = true;
    debugPrint('MeshEngine: initializing GATT server and scanner');

    try {
      await _warmBroadcastIndex();
      await _setupGattServer();
      if (!_gattReady && _running) {
        Future<void>.delayed(const Duration(seconds: 4), () {
          if (_running && !_gattReady && !_hardwareStarting) {
            _initHardware();
          }
        });
      }
      _listenForScanResults();
      await _startScanCycle();

      _scanTimer?.cancel();
      _scanTimer = Timer.periodic(_scanCycle, (_) => _startScanCycle());

      _gossipTimer?.cancel();
      _gossipTimer = Timer.periodic(_gossipInterval, (_) => _gossipWithKnownPeers());

      _cleanupTimer?.cancel();
      _cleanupTimer = Timer.periodic(const Duration(seconds: 20), (_) => _pruneState());
    } finally {
      _hardwareStarting = false;
    }
  }

  Future<void> _warmBroadcastIndex() async {
    final stored = await sl<StorageService>().getMeshBroadcasts();
    _recentBroadcastIds
      ..clear()
      ..addAll(stored
          .map((b) => b['id'] as String?)
          .whereType<String>()
          .take(_advertisedIndexSize));
  }

  // ---------------------------------------------------------------- GATT server

  Future<void> _setupGattServer() async {
    if (_gattReady) {
      await _startAdvertising();
      return;
    }

    try {
      final poweredOn = Completer<void>();
      BlePeripheral.setBleStateChangeCallback((powered) {
        _peripheralPoweredOn = powered;
        if (powered && !poweredOn.isCompleted) poweredOn.complete();
      });
      BlePeripheral.setReadRequestCallback(_handleReadRequest);
      BlePeripheral.setWriteRequestCallback(_handleWriteRequest);
      BlePeripheral.setAdvertisingStatusUpdateCallback((advertising, error) {
        if (error != null) {
          debugPrint('MeshEngine: advertising error: $error');
        } else {
          debugPrint('MeshEngine: advertising=$advertising');
        }
      });

      await BlePeripheral.initialize();

      // iOS CBPeripheralManager.add() is a no-op until state is poweredOn,
      // and the plugin's 5s addService waiter then surfaces as this timeout.
      // The first state event can also be missed because the plugin registers
      // Dart callbacks after creating the manager, so we wait briefly and retry.
      if (!_peripheralPoweredOn) {
        await Future.any([
          poweredOn.future,
          Future<void>.delayed(const Duration(seconds: 2)),
        ]);
      }

      try {
        await BlePeripheral.stopAdvertising();
      } catch (_) {}
      try {
        await BlePeripheral.clearServices();
      } catch (e) {
        debugPrint('MeshEngine: clearServices: $e');
      }

      final service = BleService(
        uuid: meshServiceUuid,
        primary: true,
        characteristics: [
          BleCharacteristic(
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
          ),
          BleCharacteristic(
            uuid: meshIdentityCharacteristicUuid,
            properties: [CharacteristicProperties.read.index],
            permissions: [AttributePermissions.readable.index],
          ),
        ],
      );

      var added = await _meshServiceHosted();
      for (var attempt = 0; attempt < 4 && !added; attempt++) {
        try {
          await BlePeripheral.addService(
            service,
            timeout: const Duration(seconds: 15),
          );
          added = true;
        } catch (e) {
          added = await _meshServiceHosted();
          if (added) break;
          debugPrint('MeshEngine: addService attempt ${attempt + 1}: $e');
          await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
        }
      }

      if (!added) {
        throw StateError('Service addition timed out');
      }

      _gattReady = true;
      debugPrint('MeshEngine: GATT server ready');
    } catch (e) {
      debugPrint('MeshEngine: GATT setup failed: $e');
      return;
    }

    await _startAdvertising();
  }

  Future<bool> _meshServiceHosted() async {
    try {
      final hosted = await BlePeripheral.getServices();
      return hosted.any(
        (id) => _normalizeUuid(id) == _normalizeUuid(meshServiceUuid),
      );
    } catch (_) {
      return false;
    }
  }

  ReadRequestResult? _handleReadRequest(
    String deviceId,
    String characteristicId,
    int offset,
    Uint8List? value,
  ) {
    final requested = _normalizeUuid(characteristicId);
    final Uint8List payload;

    if (requested == _normalizeUuid(meshIdentityCharacteristicUuid)) {
      payload = Uint8List.fromList(utf8.encode(jsonEncode({
        'id': _deviceId ?? '',
        'name': _cachedDisplayName ?? '',
        'key': _publicKey ?? '',
      })));
    } else if (requested == _normalizeUuid(meshCharacteristicUuid)) {
      payload = Uint8List.fromList(utf8.encode(jsonEncode(_recentBroadcastIds)));
    } else {
      return ReadRequestResult(value: Uint8List(0), status: 1);
    }

    // Long reads arrive as repeated requests with a growing offset. Ignoring it
    // truncated the response and corrupted the peer's JSON parse.
    if (offset <= 0) return ReadRequestResult(value: payload);
    if (offset >= payload.length) {
      return ReadRequestResult(value: Uint8List(0), offset: offset);
    }
    return ReadRequestResult(value: payload.sublist(offset), offset: offset);
  }

  WriteRequestResult? _handleWriteRequest(
    String deviceId,
    String characteristicId,
    int offset,
    Uint8List? value,
  ) {
    if (_normalizeUuid(characteristicId) != _normalizeUuid(meshCharacteristicUuid) ||
        value == null) {
      return WriteRequestResult(status: 1);
    }

    _handleInboundData(value, deviceId);
    return WriteRequestResult(status: 0);
  }

  static String _normalizeUuid(String uuid) =>
      uuid.replaceAll('-', '').toLowerCase();

  String? _cachedDisplayName;

  Future<void> _startAdvertising() async {
    final volunteer = await sl<StorageService>().getVolunteerStatus();
    if (!volunteer) {
      debugPrint('MeshEngine: volunteer offline; advertising suppressed');
      try {
        await BlePeripheral.stopAdvertising();
      } catch (_) {}
      return;
    }

    final profile = await sl<StorageService>().getProfile();
    _cachedDisplayName = profile['name'];

    try {
      await BlePeripheral.stopAdvertising();
      // A 128-bit service UUID consumes 18 of the 31 available advertising
      // bytes, so the readable display name is served from the identity
      // characteristic instead of being crammed into the advert.
      await BlePeripheral.startAdvertising(
        services: [meshServiceUuid],
        localName: 'AP-${_deviceId ?? '??????'}',
      );
    } catch (e) {
      debugPrint('MeshEngine: advertising failed: $e');
    }
  }

  // -------------------------------------------------------------------- scanning

  void _listenForScanResults() {
    _scanSubscription?.cancel();
    _scanSubscription = fbp.FlutterBluePlus.scanResults.listen(
      (results) {
        for (final result in results) {
          if (_isAnchorPoint(result)) _upsertNode(result);
        }
      },
      onError: (Object e) => debugPrint('MeshEngine: scan stream error: $e'),
    );
  }

  bool _isAnchorPoint(fbp.ScanResult result) {
    if (result.advertisementData.serviceUuids.contains(fbp.Guid(meshServiceUuid))) {
      return true;
    }
    final name = result.advertisementData.advName.isNotEmpty
        ? result.advertisementData.advName
        : result.device.platformName;
    final lower = name.toLowerCase();
    return lower.startsWith('ap-') || lower.contains('anchor');
  }

  /// Scanning is duty-cycled rather than started once: the previous single
  /// 60-second call meant discovery stopped permanently a minute after launch.
  Future<void> _startScanCycle() async {
    if (!_running) return;
    if (fbp.FlutterBluePlus.isScanningNow) return;
    if (await fbp.FlutterBluePlus.adapterState.first != fbp.BluetoothAdapterState.on) {
      return;
    }

    try {
      await fbp.FlutterBluePlus.startScan(
        timeout: _scanWindow,
        continuousUpdates: true,
        continuousDivisor: 4,
        androidUsesFineLocation: true,
        // Deliberately unfiltered: iOS peers cannot always fit the 128-bit
        // service UUID in the advert, so name-based matching has to run too.
      );
    } catch (e) {
      debugPrint('MeshEngine: startScan failed: $e');
    }
  }

  void _stopScanCycle() {
    _scanTimer?.cancel();
    _scanTimer = null;
    fbp.FlutterBluePlus.stopScan().catchError(
      (Object e) => debugPrint('MeshEngine: stopScan failed: $e'),
    );
  }

  void _upsertNode(fbp.ScanResult result) {
    final remoteId = result.device.remoteId.str;
    final isNew = !_activeNodes.containsKey(remoteId);
    _lastSeen[remoteId] = DateTime.now();

    final existing = _activeNodes[remoteId];
    final distance = _calculateDistance(result.rssi);

    if (existing != null) {
      _activeNodes[remoteId] = existing.copyWith(
        distanceMeters: distance,
        rssi: result.rssi,
      );
    } else {
      final rawName = result.device.platformName.isNotEmpty
          ? result.device.platformName
          : result.advertisementData.advName;

      _activeNodes[remoteId] = MeshNode(
        id: _friendlyFallbackName(rawName, remoteId),
        remoteId: remoteId,
        distanceMeters: distance,
        rssi: result.rssi,
        // Stable pseudo-random bearing; BLE gives no direction information.
        angleDegrees: (remoteId.hashCode.abs() % 360).toDouble(),
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
    }

    _publishNodes();

    if (isNew) {
      debugPrint('MeshEngine: discovered $remoteId, scheduling sync');
      _syncWithPeer(remoteId);
    }
  }

  String _friendlyFallbackName(String rawName, String remoteId) {
    final cleaned = rawName
        .replaceAll(RegExp(r'^(AP-|Anchor-|SOS-)', caseSensitive: false), '')
        .trim();
    if (cleaned.isNotEmpty) return cleaned;
    final suffix =
        remoteId.length >= 4 ? remoteId.substring(remoteId.length - 4) : remoteId;
    return 'Node $suffix';
  }

  void _publishNodes() {
    if (_nodeController.isClosed) return;
    _nodeController.add(_activeNodes.values.toList(growable: false));
  }

  double _calculateDistance(int rssi) {
    // Log-distance path loss with a 1 m reference of -59 dBm.
    final estimate = math.pow(10, (-59 - rssi) / 20).toDouble();
    return estimate.clamp(0.5, 2000.0);
  }

  void _pruneState() {
    final now = DateTime.now();
    var changed = false;

    _lastSeen.removeWhere((remoteId, seen) {
      if (now.difference(seen) > _nodeExpiry) {
        _activeNodes.remove(remoteId);
        changed = true;
        return true;
      }
      return false;
    });

    _seenPackets.removeWhere(
      (_, seen) => now.difference(seen) > _seenPacketRetention,
    );
    _deliveryLog.removeWhere((id, _) => !_seenPackets.containsKey(id));

    if (changed) _publishNodes();
  }

  // ------------------------------------------------------------------- inbound

  Future<void> _handleInboundData(Uint8List rawData, String fromDeviceId) async {
    MeshPacket packet;
    try {
      final decoded = jsonDecode(utf8.decode(rawData));
      if (decoded is! Map) {
        debugPrint('MeshEngine: ignoring non-object payload from $fromDeviceId');
        return;
      }
      packet = MeshPacket.fromJson(Map<String, dynamic>.from(decoded));
    } catch (e) {
      debugPrint('MeshEngine: undecodable packet from $fromDeviceId: $e');
      return;
    }

    if (packet.payload.length > MeshPacket.maxPayloadLength) {
      debugPrint('MeshEngine: dropping oversized packet ${packet.id}');
      return;
    }

    if (_seenPackets.containsKey(packet.id)) {
      // Already handled via another path; still record that this peer has it so
      // we do not push it back to them.
      _deliveryLog.putIfAbsent(packet.id, () => {}).add(fromDeviceId);
      return;
    }
    _seenPackets[packet.id] = DateTime.now();
    _deliveryLog.putIfAbsent(packet.id, () => {}).add(fromDeviceId);

    packet = packet.copyWith(sourceRemoteId: fromDeviceId);
    packet = await _decryptIfNeeded(packet);

    _learnPeerIdentity(fromDeviceId, packet.senderId, packet.senderName);

    debugPrint('MeshEngine: received ${packet.type} from ${packet.senderName}');
    if (!_packetController.isClosed) _packetController.add(packet);

    if (packet.isBroadcast) {
      // Store with a decremented budget so it keeps spreading through gossip,
      // but only while it still has hops left.
      if (packet.ttl > 0) {
        await sl<StorageService>().saveMeshBroadcast(
          packet.copyWith(ttl: packet.ttl - 1).toJson(),
        );
        _rememberBroadcastId(packet.id);
        _gossipWithKnownPeers(exclude: fromDeviceId);
      }
    }

    if (packet.type == 'CHAT') {
      _sendAck(fromDeviceId, packet.sequence);
    }
  }

  Future<MeshPacket> _decryptIfNeeded(MeshPacket packet) async {
    if (!packet.encrypted) return packet;

    final peerKey = packet.senderPublicKey;
    if (peerKey == null || peerKey.isEmpty) {
      debugPrint('MeshEngine: encrypted packet ${packet.id} carried no key');
      return packet.copyWith(readable: false);
    }

    try {
      final cleartext =
          await sl<EncryptionService>().decryptFrom(peerKey, packet.payload);
      return packet.copyWith(payload: cleartext, readable: true);
    } on DecryptionFailure catch (e) {
      debugPrint('MeshEngine: could not decrypt ${packet.id}: $e');
      return packet.copyWith(readable: false);
    }
  }

  void _learnPeerIdentity(String remoteId, String stableId, String displayName) {
    final node = _activeNodes[remoteId];
    if (node == null) return;
    if (node.stableId == stableId && node.id == displayName) return;

    _activeNodes[remoteId] = node.copyWith(
      stableId: stableId,
      id: displayName.isNotEmpty ? displayName : node.id,
    );
    _publishNodes();
  }

  void _rememberBroadcastId(String id) {
    if (_recentBroadcastIds.contains(id)) return;
    _recentBroadcastIds.insert(0, id);
    if (_recentBroadcastIds.length > _advertisedIndexSize) {
      _recentBroadcastIds.removeLast();
    }
  }

  // ------------------------------------------------------------------- outbound

  Future<MeshPacket> _buildPacket(
    String payload,
    String type, {
    int? ttl,
    int? sequence,
  }) async {
    final profile = await sl<StorageService>().getProfile();
    return MeshPacket(
      senderId: _deviceId ?? await sl<StorageService>().getDeviceId(),
      senderName: profile['name'] ?? 'Unknown',
      payload: payload,
      type: type,
      // Callers supply the sequence for traffic they need to correlate with an
      // acknowledgement; anything else just takes the next engine sequence.
      sequence: sequence ?? _sequenceNumber++,
      ttl: ttl ?? MeshPacket.defaultTtl,
    );
  }

  /// Queues a broadcast into the local store; gossip carries it to peers.
  Future<void> broadcastPacket(String payload, String type) async {
    final packet = await _buildPacket(payload, type);

    _seenPackets[packet.id] = DateTime.now();
    await sl<StorageService>().saveMeshBroadcast(packet.toJson());
    _rememberBroadcastId(packet.id);

    _gossipWithKnownPeers();
  }

  Future<SendOutcome> sendDirectPacket(
    String targetRemoteId,
    String cleartext,
    String type, {
    int? sequence,
  }) {
    return _enqueue<SendOutcome>(
      'send $type to $targetRemoteId',
      () => _deliverDirectly(targetRemoteId, cleartext, type, sequence: sequence),
      SendOutcome.failed,
    );
  }

  Future<void> _sendAck(String targetRemoteId, int sequence) async {
    await _enqueue<SendOutcome>(
      'ack to $targetRemoteId',
      () => _deliverDirectly(targetRemoteId, sequence.toString(), 'ACK'),
      SendOutcome.failed,
    );
  }

  Future<SendOutcome> _deliverDirectly(
    String remoteId,
    String cleartext,
    String type, {
    int? sequence,
  }) async {
    final device = fbp.BluetoothDevice.fromId(remoteId);

    try {
      await _connect(device);
      final characteristics = await _discover(device);
      final dataChar = characteristics[meshCharacteristicUuid];
      if (dataChar == null) throw StateError('peer exposes no mesh characteristic');

      final identity = await _readIdentity(characteristics[meshIdentityCharacteristicUuid]);
      if (identity != null) {
        _learnPeerIdentity(remoteId, identity.id, identity.name);
      }

      var packet = await _buildPacket(cleartext, type, ttl: 0, sequence: sequence);
      final peerKey = identity?.publicKey;

      if (peerKey != null && peerKey.isNotEmpty) {
        final ciphertext =
            await sl<EncryptionService>().encryptFor(peerKey, cleartext);
        packet = MeshPacket(
          id: packet.id,
          senderId: packet.senderId,
          senderName: packet.senderName,
          payload: ciphertext,
          type: packet.type,
          sequence: packet.sequence,
          ttl: 0,
          senderPublicKey: _publicKey,
          encrypted: true,
        );
      } else {
        debugPrint('MeshEngine: no peer key for $remoteId, sending in the clear');
      }

      await dataChar.write(
        Uint8List.fromList(utf8.encode(jsonEncode(packet.toJson()))),
        withoutResponse: false,
      );

      return SendOutcome(delivered: true, encrypted: packet.encrypted);
    } finally {
      await _disconnect(device);
    }
  }

  // --------------------------------------------------------------------- gossip

  void _gossipWithKnownPeers({String? exclude}) {
    for (final remoteId in _activeNodes.keys.toList(growable: false)) {
      if (remoteId == exclude) continue;
      _syncWithPeer(remoteId);
    }
  }

  /// Coalesces sync requests: a burst of broadcasts across several peers used
  /// to queue one radio session per broadcast per peer, and the queue could
  /// grow far longer than the data was useful for.
  Future<void> _syncWithPeer(String remoteId) {
    if (_pendingSyncs.contains(remoteId)) return Future.value();
    _pendingSyncs.add(remoteId);

    return _enqueue<void>(
      'sync with $remoteId',
      () async {
        // Cleared before the session runs so anything stored while we are
        // talking to this peer can schedule a follow-up round.
        _pendingSyncs.remove(remoteId);
        await _performSync(remoteId);
      },
      null,
    ).whenComplete(() => _pendingSyncs.remove(remoteId));
  }

  Future<void> _performSync(String remoteId) async {
    final device = fbp.BluetoothDevice.fromId(remoteId);

    try {
      await _connect(device);
      final characteristics = await _discover(device);
      final dataChar = characteristics[meshCharacteristicUuid];
      if (dataChar == null) return;

      final identity = await _readIdentity(characteristics[meshIdentityCharacteristicUuid]);
      if (identity != null) {
        _learnPeerIdentity(remoteId, identity.id, identity.name);
      }

      final peerIds = await _readBroadcastIndex(dataChar);
      final ours = await sl<StorageService>().getMeshBroadcasts();

      var pushed = 0;
      for (final stored in ours) {
        if (pushed >= _maxPacketsPerSyncSession) break;

        final packet = MeshPacket.fromJson(stored);
        if (packet.ttl <= 0) continue;
        if (peerIds.contains(packet.id)) continue;
        if (_deliveryLog[packet.id]?.contains(remoteId) ?? false) continue;

        await dataChar.write(
          Uint8List.fromList(utf8.encode(jsonEncode(packet.toJson()))),
          withoutResponse: false,
        );
        _deliveryLog.putIfAbsent(packet.id, () => {}).add(remoteId);
        pushed++;
        await Future.delayed(const Duration(milliseconds: 250));
      }

      if (pushed > 0) {
        debugPrint('MeshEngine: pushed $pushed packet(s) to $remoteId');
      }
    } finally {
      await _disconnect(device);
    }
  }

  Future<Set<String>> _readBroadcastIndex(
    fbp.BluetoothCharacteristic characteristic,
  ) async {
    try {
      final raw = await characteristic.read().timeout(const Duration(seconds: 6));
      final decoded = jsonDecode(utf8.decode(raw));
      if (decoded is! List) return {};
      return decoded.whereType<String>().toSet();
    } catch (e) {
      debugPrint('MeshEngine: could not read peer index: $e');
      return {};
    }
  }

  Future<_PeerIdentity?> _readIdentity(
    fbp.BluetoothCharacteristic? characteristic,
  ) async {
    if (characteristic == null) return null;
    try {
      final raw = await characteristic.read().timeout(const Duration(seconds: 6));
      final decoded = jsonDecode(utf8.decode(raw));
      if (decoded is! Map) return null;
      return _PeerIdentity(
        id: (decoded['id'] as String?) ?? '',
        name: (decoded['name'] as String?) ?? '',
        publicKey: decoded['key'] as String?,
      );
    } catch (e) {
      debugPrint('MeshEngine: could not read peer identity: $e');
      return null;
    }
  }

  // ----------------------------------------------------------- GATT primitives

  Future<void> _connect(fbp.BluetoothDevice device) async {
    await device.connect(timeout: const Duration(seconds: 10), autoConnect: false);
    if (Platform.isAndroid) {
      try {
        await device.requestMtu(512);
      } catch (e) {
        debugPrint('MeshEngine: MTU negotiation failed: $e');
      }
    }
  }

  Future<Map<String, fbp.BluetoothCharacteristic>> _discover(
    fbp.BluetoothDevice device,
  ) async {
    final services =
        await device.discoverServices().timeout(const Duration(seconds: 8));
    final meshService = services
        .where((s) => s.uuid == fbp.Guid(meshServiceUuid))
        .firstOrNull;
    if (meshService == null) throw StateError('peer exposes no mesh service');

    final result = <String, fbp.BluetoothCharacteristic>{};
    for (final characteristic in meshService.characteristics) {
      if (characteristic.uuid == fbp.Guid(meshCharacteristicUuid)) {
        result[meshCharacteristicUuid] = characteristic;
      } else if (characteristic.uuid == fbp.Guid(meshIdentityCharacteristicUuid)) {
        result[meshIdentityCharacteristicUuid] = characteristic;
      }
    }
    return result;
  }

  Future<void> _disconnect(fbp.BluetoothDevice device) async {
    try {
      await device.disconnect();
    } catch (e) {
      debugPrint('MeshEngine: disconnect failed: $e');
    }
  }

  /// Runs [operation] after every previously queued radio operation has
  /// settled, returning [fallback] if it fails or overruns.
  Future<T> _enqueue<T>(
    String label,
    Future<T> Function() operation,
    T fallback,
  ) {
    final completer = Completer<T>();

    _gattQueue = _gattQueue.then((_) async {
      if (!_running) {
        completer.complete(fallback);
        return;
      }
      try {
        completer.complete(await operation().timeout(_gattOpTimeout));
      } catch (e) {
        debugPrint('MeshEngine: $label failed: $e');
        completer.complete(fallback);
      }
    });

    return completer.future;
  }

  /// Re-reads the profile and restarts the advert so a renamed device is
  /// identified correctly by peers.
  Future<void> refreshIdentity() async {
    if (!_gattReady) return;
    await _startAdvertising();
  }

  void stop() {
    _running = false;
    _gattReady = false;
    _hardwareStarting = false;
    _stopScanCycle();
    _gossipTimer?.cancel();
    _cleanupTimer?.cancel();
    _scanSubscription?.cancel();
    _adapterSubscription?.cancel();
    _scanSubscription = null;
    _adapterSubscription = null;

    BlePeripheral.stopAdvertising().catchError(
      (Object e) => debugPrint('MeshEngine: stopAdvertising failed: $e'),
    );

    _activeNodes.clear();
    _lastSeen.clear();
    _pendingSyncs.clear();
    _publishNodes();
  }

  Future<void> dispose() async {
    stop();
    await _nodeController.close();
    await _packetController.close();
  }
}

class _PeerIdentity {
  final String id;
  final String name;
  final String? publicKey;
  const _PeerIdentity({required this.id, required this.name, this.publicKey});
}
