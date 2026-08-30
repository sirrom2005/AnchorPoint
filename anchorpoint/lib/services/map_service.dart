import 'package:flutter/foundation.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_map/flutter_map.dart';

class MapService {
  static final MapService _instance = MapService._internal();
  factory MapService() => _instance;
  MapService._internal();

  static const String storeName = 'AnchorPoint_Offline_Map';
  static const String tileUrlTemplate = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String userAgent = 'com.anchorpoint.app';

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    await FMTCObjectBoxBackend().initialise();
    await FMTCStore(storeName).manage.create();
    _initialized = true;
  }

  TileProvider getTileProvider() {
    if (!_initialized) {
      return NetworkTileProvider();
    }
    return FMTCStore(storeName).getTileProvider(
      settings: FMTCTileProviderSettings(
        behavior: CacheBehavior.cacheFirst,
      ),
    );
  }

  /// Caches tiles around [center] out to [radiusKm], reporting progress.
  ///
  /// The download is a stream, so the previous `await` on it returned
  /// immediately and callers reported success before a single tile was written.
  Future<void> downloadCurrentRegion(
    LatLng center,
    double radiusKm,
    int minZoom,
    int maxZoom, {
    void Function(double percentage)? onProgress,
  }) async {
    await initialize();

    // Honours the requested radius; the old fixed 0.02-degree rectangle
    // ignored it entirely.
    final region = CircleRegion(center, radiusKm);

    final progress = FMTCStore(storeName).download.startForeground(
          region: region.toDownloadable(
            minZoom: minZoom,
            maxZoom: maxZoom,
            options: TileLayer(
              urlTemplate: tileUrlTemplate,
              userAgentPackageName: userAgent,
            ),
          ),
          skipExistingTiles: true,
        );

    await for (final event in progress) {
      onProgress?.call(event.percentageProgress);
    }
  }

  Future<String> getCacheSize() async {
    try {
      final stats = await FMTCStore(storeName).stats.all;
      return '${(stats.size / 1024).toStringAsFixed(1)} MB';
    } catch (e) {
      debugPrint('MapService: could not read cache stats: $e');
      return 'unavailable';
    }
  }

  Future<void> clearCache() async {
    await FMTCStore(storeName).manage.reset();
  }
}
