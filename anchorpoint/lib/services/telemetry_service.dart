import 'dart:async';
import 'dart:math';
import 'package:battery_plus/battery_plus.dart';
import 'package:geolocator/geolocator.dart';

class TelemetryData {
  final double batteryLevel;
  final double consumptionRate;
  final double latitude;
  final double longitude;
  final String geohash;

  TelemetryData({
    required this.batteryLevel,
    required this.consumptionRate,
    required this.latitude,
    required this.longitude,
    required this.geohash,
  });
}

class TelemetryService {
  static final TelemetryService _instance = TelemetryService._internal();
  factory TelemetryService() => _instance;
  TelemetryService._internal();

  final _battery = Battery();
  final _random = Random();

  Future<void> initialize() async {
    bool serviceEnabled;
    LocationPermission permission;

    serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return;
    }
    
    if (permission == LocationPermission.deniedForever) return;
  }

  Stream<TelemetryData> get telemetryStream async* {
    while (true) {
      final batteryLevel = (await _battery.batteryLevel).toDouble();
      
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 5),
        );
      } catch (e) {
        // Fallback to last known or default if GPS is shielded
        position = await Geolocator.getLastKnownPosition();
      }

      yield TelemetryData(
        batteryLevel: batteryLevel,
        consumptionRate: 2.1 + (_random.nextDouble() * 0.2), // Still simulated for now
        latitude: position?.latitude ?? 17.9712,
        longitude: position?.longitude ?? -76.7928,
        geohash: 'd71r9', // Mock geohash for now
      );
      
      await Future.delayed(const Duration(seconds: 15));
    }
  }

  double getSignalStrength(String nodeId) {
    // Simulating signal strength based on distance/id
    return -70.0 - _random.nextInt(20);
  }
}