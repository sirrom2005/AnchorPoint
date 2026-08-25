import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_map/flutter_map.dart';

class MapService {
  static final MapService _instance = MapService._internal();
  factory MapService() => _instance;
  MapService._internal();

  static const String storeName = 'AnchorPoint_Offline_Map';
  
  Future<void> initialize() async {
    await FMTCObjectBoxBackend().initialise();
    final store = FMTCStore(storeName);
    await store.manage.create();
  }

  TileProvider getTileProvider() {
    return FMTCStore(storeName).getTileProvider(
      settings: FMTCTileProviderSettings(
        behavior: CacheBehavior.cacheFirst,
      ),
    );
  }

  Future<void> downloadCurrentRegion(
    LatLng center,
    double radiusKm,
    int minZoom,
    int maxZoom,
  ) async {
    final store = FMTCStore(storeName);
    
    // Using RectangleRegion
    final region = RectangleRegion(
      LatLngBounds(
        LatLng(center.latitude - 0.02, center.longitude - 0.02),
        LatLng(center.latitude + 0.02, center.longitude + 0.02),
      ),
    );

    await store.download.startForeground(
      region: region.toDownloadable(
        minZoom: minZoom,
        maxZoom: maxZoom,
        options: TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.anchorpoint.app',
        ),
      ),
    );
  }

  Future<String> getCacheSize() async {
    final store = FMTCStore(storeName);
    final stats = await store.stats.all;
    final double sizeMb = stats.size;
    
    return '${sizeMb.toStringAsFixed(1)} MB';
  }

  Future<void> clearCache() async {
    final store = FMTCStore(storeName);
    await store.manage.reset();
  }
}