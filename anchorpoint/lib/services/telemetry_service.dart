import 'dart:async';
import 'dart:math';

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

  final _random = Random();

  Stream<TelemetryData> get telemetryStream async* {
    while (true) {
      yield TelemetryData(
        batteryLevel: 92.0 - (_random.nextDouble() * 0.5),
        consumptionRate: 2.1 + (_random.nextDouble() * 0.2),
        latitude: 17.9712 + (_random.nextDouble() * 0.0001),
        longitude: -76.7928 + (_random.nextDouble() * 0.0001),
        geohash: 'd71r9',
      );
      await Future.delayed(const Duration(seconds: 10));
    }
  }

  double getSignalStrength(String nodeId) {
    // Simulating signal strength based on distance/id
    return -70.0 - _random.nextInt(20);
  }
}