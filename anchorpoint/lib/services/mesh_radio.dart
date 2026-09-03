import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';

/// Dart face of the native BLE + Wi-Fi radio.
///
/// Packet format, encryption, and gossip stay in [MeshEngine]. Scanning,
/// advertising, GATT, and Wi-Fi Direct / Bonjour sockets run in Android and
/// iOS code so CoreBluetooth / BluetoothGatt are driven on their own queues
/// instead of through a generic plugin.
class MeshRadio {
  MeshRadio._();
  static final MeshRadio instance = MeshRadio._();

  static const _methods = MethodChannel('com.rohanmorris.anchorpoint/mesh_radio');
  static const _events = EventChannel('com.rohanmorris.anchorpoint/mesh_radio_events');

  Stream<Map<String, dynamic>>? _eventStream;

  Stream<Map<String, dynamic>> get events {
    _eventStream ??= _events.receiveBroadcastStream().map(_asMap);
    return _eventStream!;
  }

  Future<Map<String, dynamic>> start({
    required String deviceId,
    required String displayName,
    required String identityJson,
    required String broadcastIndexJson,
    required bool bleEnabled,
    required bool wifiEnabled,
    required double txPower,
  }) async {
    final result = await _methods.invokeMethod<Map<dynamic, dynamic>>('start', {
      'deviceId': deviceId,
      'displayName': displayName,
      'identityJson': identityJson,
      'broadcastIndexJson': broadcastIndexJson,
      'bleEnabled': bleEnabled,
      'wifiEnabled': wifiEnabled,
      'txPower': txPower,
    });
    return _asMap(result);
  }

  Future<void> stop() => _methods.invokeMethod<void>('stop');

  Future<void> setIdentity({
    required String displayName,
    required String identityJson,
  }) {
    return _methods.invokeMethod<void>('setIdentity', {
      'displayName': displayName,
      'identityJson': identityJson,
    });
  }

  Future<void> setBroadcastIndex(String broadcastIndexJson) {
    return _methods.invokeMethod<void>('setBroadcastIndex', {
      'json': broadcastIndexJson,
    });
  }

  Future<void> startScan() => _methods.invokeMethod<void>('startScan');

  Future<void> stopScan() => _methods.invokeMethod<void>('stopScan');

  Future<void> connect(String remoteId) {
    return _methods.invokeMethod<void>('connect', {'remoteId': remoteId});
  }

  Future<void> disconnect(String remoteId) {
    return _methods.invokeMethod<void>('disconnect', {'remoteId': remoteId});
  }

  Future<Map<String, dynamic>?> readIdentity(String remoteId) async {
    final result = await _methods.invokeMethod<Map<dynamic, dynamic>>(
      'readIdentity',
      {'remoteId': remoteId},
    );
    if (result == null) return null;
    return _asMap(result);
  }

  Future<List<String>> readBroadcastIndex(String remoteId) async {
    final result = await _methods.invokeMethod<List<dynamic>>(
      'readBroadcastIndex',
      {'remoteId': remoteId},
    );
    if (result == null) return const [];
    return result.whereType<String>().toList(growable: false);
  }

  Future<void> writePacket(String remoteId, Uint8List payload) {
    return _methods.invokeMethod<void>('writePacket', {
      'remoteId': remoteId,
      'payload': payload,
    });
  }

  Future<Map<String, dynamic>> getState() async {
    final result = await _methods.invokeMethod<Map<dynamic, dynamic>>('getState');
    return _asMap(result);
  }

  Future<void> setAdvertising(bool enabled) {
    return _methods.invokeMethod<void>('setAdvertising', {'enabled': enabled});
  }

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    return const {};
  }
}

bool isWifiRemoteId(String remoteId) => remoteId.startsWith('wifi:');
