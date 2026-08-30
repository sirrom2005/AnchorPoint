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

Future<void> setupServiceLocator() async {
  // 1. Core Persistence
  final storage = StorageService();
  sl.registerSingleton<StorageService>(storage);

  // 2. Encryption
  final encryption = EncryptionService();
  await encryption.initialize();
  sl.registerSingleton<EncryptionService>(encryption);

  // 3. Mapping — ObjectBox must not block the native splash screen.
  final mapService = MapService();
  sl.registerSingleton<MapService>(mapService);
  unawaited(mapService.initialize());

  // 4. Hardware/Network
  sl.registerLazySingleton<TelemetryService>(() => TelemetryService());
  sl.registerLazySingleton<MeshEngine>(() => MeshEngine());
  sl.registerLazySingleton<AlertService>(() => AlertService());
  
  // 5. High Level Business Logic
  sl.registerLazySingleton<MeshService>(() => MeshService());
}