import 'dart:async';
import 'package:flutter/foundation.dart';
import '../mesh_broadcast.dart';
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

  static const int _maxRetainedBroadcasts = 100;

  MeshStatus _status = MeshStatus.initializing;
  MeshStatus get status => _status;

  String? _permissionError;
  String? get permissionError => _permissionError;

  List<MeshNode> _discoveredNodes = const [];
  final List<MeshBroadcast> _broadcasts = [];

  bool _isSOSActive = false;
  bool get isSOSActive => _isSOSActive;

  String _deviceId = '';

  final StreamController<MeshPacket> _messageStream =
      StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get incomingMessages => _messageStream.stream;

  /// Fired for chat that arrived while no conversation screen was open.
  final StreamController<MeshPacket> _backgroundChat =
      StreamController<MeshPacket>.broadcast();
  Stream<MeshPacket> get backgroundChat => _backgroundChat.stream;

  StreamSubscription? _adapterSubscription;
  StreamSubscription? _nodeSubscription;
  StreamSubscription? _packetSubscription;

  bool _radioStarted = false;

  MeshService() {
    unawaited(_hydrateLocalState());
  }

  /// Restores cached SOS/resources without touching the radio.
  Future<void> _hydrateLocalState() async {
    _deviceId = await _storageService.getDeviceId();
    _isSOSActive = await _storageService.getSOSActive();
    await _restoreCachedBroadcasts();
    notifyListeners();
  }

  /// Starts BLE after the first frame so launch is not blocked on GATT.
  Future<void> startRadio() async {
    if (_radioStarted) return;
    _radioStarted = true;

    _adapterSubscription = _engine.radioStatus.listen((event) {
      if (event.bleOn || event.wifiOn) {
        if (_status != MeshStatus.error) _status = MeshStatus.scanning;
      } else {
        _status = MeshStatus.bluetoothOff;
      }
      notifyListeners();
    });

    _nodeSubscription = _engine.discoveredNodes.listen((nodes) {
      _discoveredNodes = nodes;
      notifyListeners();
    });

    _packetSubscription = _engine.inboundPackets.listen(_processInboundPacket);

    try {
      await _engine.start();
      if (_status == MeshStatus.initializing) _status = MeshStatus.scanning;
    } catch (e) {
      debugPrint('MeshService: engine failed to start: $e');
      _status = MeshStatus.error;
      _permissionError = e is StateError ? e.message : '$e';
    }
    notifyListeners();
  }

  /// Broadcasts survive a restart via the 24 h store-and-forward cache, so the
  /// log is not empty every time the app is reopened.
  Future<void> _restoreCachedBroadcasts() async {
    final stored = await _storageService.getMeshBroadcasts();
    for (final record in stored) {
      final broadcast = MeshBroadcast.fromStored(record);
      if (broadcast == null) continue;
      if (broadcast.senderId == _deviceId) continue;
      _broadcasts.add(broadcast);
    }
    _broadcasts.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    notifyListeners();
  }

  void _processInboundPacket(MeshPacket packet) {
    // Identity is the stable device id, not a display name, so two users who
    // never edited their profile no longer silence each other.
    if (packet.senderId == _deviceId) return;

    debugPrint('MeshService: processing ${packet.type} from ${packet.senderName}');

    switch (packet.type) {
      case 'CHAT':
        unawaited(_persistIncomingChat(packet));
        final chatOpen = _messageStream.hasListener;
        if (!_messageStream.isClosed) _messageStream.add(packet);
        if (!chatOpen && !_backgroundChat.isClosed) _backgroundChat.add(packet);
        break;
      case 'ACK':
        unawaited(_persistAck(packet));
        if (!_messageStream.isClosed) _messageStream.add(packet);
        break;

      case 'SOS':
        if (_recordBroadcast(packet)) {
          _alertService.triggerSOSAlert(
            senderName: packet.senderName,
            category: 'MESH SOS',
            message: packet.payload,
          );
        }
        break;

      case 'RESOURCE':
        _recordBroadcast(packet);
        break;

      default:
        debugPrint('MeshService: ignoring unknown packet type ${packet.type}');
    }
  }

  /// Returns true when this is genuinely new, so callers only alarm once.
  bool _recordBroadcast(MeshPacket packet) {
    if (_broadcasts.any((b) => b.id == packet.id)) return false;

    _broadcasts.insert(0, MeshBroadcast.fromPacket(packet));
    if (_broadcasts.length > _maxRetainedBroadcasts) {
      _broadcasts.removeRange(_maxRetainedBroadcasts, _broadcasts.length);
    }
    notifyListeners();
    return true;
  }

  Iterable<String> _threadIdsFor(MeshPacket packet) {
    final ids = <String>{packet.senderId};
    final remote = packet.sourceRemoteId;
    if (remote != null && remote.isNotEmpty) ids.add(remote);
    for (final node in _discoveredNodes) {
      if (node.stableId == packet.senderId) ids.add(node.remoteId);
    }
    return ids.where((id) => id.isNotEmpty);
  }

  Future<void> _persistIncomingChat(MeshPacket packet) async {
    final message = {
      'sender': 'THEM',
      'cleartext': packet.readable
          ? packet.payload
          : 'Message could not be decrypted.',
      'readable': packet.readable,
      'sentAt': DateTime.now().toIso8601String(),
      'status': 'UNREAD',
      'packetId': packet.id,
    };
    for (final threadId in _threadIdsFor(packet)) {
      await _storageService.saveChatMessage(threadId, message);
    }
    notifyListeners();
  }

  Future<void> _persistAck(MeshPacket packet) async {
    final seq = int.tryParse(packet.payload);
    if (seq == null) return;
    for (final threadId in _threadIdsFor(packet)) {
      await _storageService.markChatAck(threadId, seq, 'READ');
    }
  }

  /// Chat is opened with a snapshot; identity is learned after the first GATT
  /// read. Always prefer the live node so inbound packets match.
  MeshNode resolvePeer(MeshNode snapshot) {
    for (final node in _discoveredNodes) {
      if (node.remoteId == snapshot.remoteId) return node;
      if (snapshot.stableId != null &&
          snapshot.stableId!.isNotEmpty &&
          node.stableId == snapshot.stableId) {
        return node;
      }
    }
    return snapshot;
  }

  /// [sequence] is echoed back in the peer's ACK, so the UI can mark the exact
  /// message as read.
  Future<SendOutcome> sendChatMessage(
    String targetRemoteId,
    String text, {
    required int sequence,
  }) {
    return _engine.sendDirectPacket(
      targetRemoteId,
      text,
      'CHAT',
      sequence: sequence,
    );
  }

  /// Broadcasts an emergency. Returns the number of directly reachable peers so
  /// the caller can confirm what actually happened.
  Future<int> broadcastSOS(Map<String, dynamic> data) async {
    _isSOSActive = true;
    await _storageService.setSOSActive(true);
    notifyListeners();

    final notes = (data['notes'] as String?)?.trim() ?? '';
    final category = data['category'] as String? ?? 'GENERAL';
    final headcount = data['headcount'];
    final oxygen = data['requiresOxygen'] == true;
    final formula = data['requiresInfantFormula'] == true;
    final lat = data['latitude'];
    final lon = data['longitude'];

    final parts = <String>[category];
    if (headcount != null) parts.add('n=$headcount');
    if (oxygen) parts.add('O2');
    if (formula) parts.add('FORMULA');
    if (notes.isNotEmpty) parts.add(notes);
    if (lat is num && lon is num && (lat != 0 || lon != 0)) {
      parts.add('${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}');
    }
    final payload = parts.join(' | ');

    await _engine.broadcastPacket(payload, 'SOS');
    return _discoveredNodes.length;
  }

  Future<void> resolveSOS() async {
    _isSOSActive = false;
    await _storageService.setSOSActive(false);
    notifyListeners();
  }

  Future<int> broadcastResource(Map<String, dynamic> data) async {
    final details = (data['details'] as String?)?.trim() ?? '';
    final type = data['type'] as String? ?? 'SUPPLIES';
    final payload = details.isEmpty ? 'HAS $type' : 'HAS $type: $details';

    await _engine.broadcastPacket(payload, 'RESOURCE');
    return _discoveredNodes.length;
  }

  List<MeshNode> get currentNodes => _discoveredNodes;

  List<MeshBroadcast> get recentBroadcasts => List.unmodifiable(_broadcasts);

  /// SOS traffic surfaced to volunteers, newest first.
  List<MeshBroadcast> get activeRequests =>
      _broadcasts.where((b) => b.isUrgent).toList(growable: false);

  /// Searches resource offers actually received over the mesh. The previous
  /// implementation filtered `MeshNode.resources`, which is never populated by
  /// BLE discovery, so it could never return a result.
  List<MeshBroadcast> searchBroadcasts(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return const [];

    return _broadcasts
        .where((b) =>
            b.content.toLowerCase().contains(trimmed) ||
            b.senderName.toLowerCase().contains(trimmed))
        .toList(growable: false);
  }

  void simulateInboundSOS() {
    _alertService.triggerSOSAlert(
      senderName: 'Demo Node',
      category: 'MEDICAL',
      message: 'SIMULATED EMERGENCY SIGNAL',
    );
  }

  @override
  void dispose() {
    _adapterSubscription?.cancel();
    _nodeSubscription?.cancel();
    _packetSubscription?.cancel();
    _messageStream.close();
    _backgroundChat.close();
    super.dispose();
  }
}
