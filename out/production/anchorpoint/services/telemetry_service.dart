import 'dart:async';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'permission_coordinator.dart';

class TelemetryData {
  final double batteryLevel;

  /// Battery drain in percent per hour, measured across samples. Null until two
  /// samples have been taken.
  final double? consumptionRate;

  final double latitude;
  final double longitude;
  final double accuracyMeters;

  /// False when no position could be obtained, so callers can avoid presenting
  /// a stale or absent fix as though it were current.
  final bool hasFix;

  const TelemetryData({
    required this.batteryLevel,
    required this.consumptionRate,
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.hasFix,
  });
}

class TelemetryService {
  static final TelemetryService _instance = TelemetryService._internal();
  factory TelemetryService() => _instance;
  TelemetryService._internal();

  static const Duration _sampleInterval = Duration(seconds: 15);
  static const LocationSettings _locationSettings = LocationSettings(
    accuracy: LocationAccuracy.high,
    timeLimit: Duration(seconds: 8),
  );

  final _battery = Battery();
  final StreamController<TelemetryData> _controller =
      StreamController<TelemetryData>.broadcast(onCancel: () {});

  Timer? _timer;
  bool _locationAvailable = false;

  TelemetryData? _latest;

  /// Most recent sample, so newly mounted screens can render immediately
  /// instead of waiting a full interval.
  TelemetryData? get latest => _latest;

  Stream<TelemetryData> get telemetryStream => _controller.stream;

  double? _lastBatteryLevel;
  DateTime? _lastBatteryAt;

  Future<void> initialize() async {
    _locationAvailable = await _ensureLocationPermission();

    _timer?.cancel();
    _timer = Timer.periodic(_sampleInterval, (_) => refresh());
    await refresh();
  }

  Future<bool> _ensureLocationPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await PermissionCoordinator.serialize(
        'telemetry location',
        Geolocator.requestPermission,
        LocationPermission.denied,
      );
    }

    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  Future<TelemetryData> refresh() async {
    final batteryLevel = await _readBatteryLevel();
    final position = await _readPosition();

    final sample = TelemetryData(
      batteryLevel: batteryLevel,
      consumptionRate: _updateConsumptionRate(batteryLevel),
      latitude: position?.latitude ?? 0,
      longitude: position?.longitude ?? 0,
      accuracyMeters: position?.accuracy ?? 0,
      hasFix: position != null,
    );

    _latest = sample;
    if (!_controller.isClosed) _controller.add(sample);
    return sample;
  }

  Future<double> _readBatteryLevel() async {
    try {
      return (await _battery.batteryLevel).toDouble();
    } catch (e) {
      debugPrint('TelemetryService: battery read failed: $e');
      return _latest?.batteryLevel ?? 0;
    }
  }

  Future<Position?> _readPosition() async {
    if (!_locationAvailable) {
      // Permission may have been granted from system settings since launch.
      _locationAvailable = await _ensureLocationPermission();
      if (!_locationAvailable) return null;
    }

    try {
      return await Geolocator.getCurrentPosition(locationSettings: _locationSettings);
    } catch (e) {
      debugPrint('TelemetryService: GPS unavailable ($e), trying last known');
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return null;
      }
    }
  }

  /// Derives real drain from consecutive battery samples rather than reporting a
  /// randomised figure.
  double? _updateConsumptionRate(double level) {
    final now = DateTime.now();
    final previousLevel = _lastBatteryLevel;
    final previousAt = _lastBatteryAt;

    _lastBatteryLevel = level;
    _lastBatteryAt = now;

    if (previousLevel == null || previousAt == null) return _latest?.consumptionRate;

    final hours = now.difference(previousAt).inMilliseconds / 3600000.0;
    if (hours <= 0) return _latest?.consumptionRate;

    final drained = previousLevel - level;
    if (drained <= 0) return _latest?.consumptionRate;

    final rate = drained / hours;
    final previousRate = _latest?.consumptionRate;
    // Smooth the reading; a single 1% tick over 15 s implies an absurd rate.
    return previousRate == null ? rate : (previousRate * 0.7) + (rate * 0.3);
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _controller.close();
  }
}
