import 'dart:async';

import 'package:get_it/get_it.dart';
import 'alert_service.dart';
import 'encryption_service.dart';
import 'map_service.dart';
import 'mesh_service.dart';
import 'storage_service.dart';
import 'telemetry_service.dart';
import 'mesh_engine.dart';

final GetIt sl = GetIt.instance;

/// Registers services without waiting on BLE, GPS, ObjectBox, or keygen.
/// Those start after the first frame so the launch screen is not held.
void setupServiceLocator() {
  if (sl.isRegistered<StorageService>()) return;

  sl.registerSingleton<StorageService>(StorageService());

  final encryption = EncryptionService();
  sl.registerSingleton<EncryptionService>(encryption);
  unawaited(encryption.initialize());

  final mapService = MapService();
  sl.registerSingleton<MapService>(mapService);
  unawaited(mapService.initialize());

  sl.registerLazySingleton<TelemetryService>(() => TelemetryService());
  sl.registerLazySingleton<MeshEngine>(() => MeshEngine());
  sl.registerLazySingleton<AlertService>(() => AlertService());
  sl.registerSingleton<MeshService>(MeshService());
}
