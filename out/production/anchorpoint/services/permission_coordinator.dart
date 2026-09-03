import 'dart:async';
import 'package:flutter/foundation.dart';

/// Serializes runtime permission requests.
///
/// The mesh engine (via permission_handler) and telemetry (via geolocator) both
/// ask for location at startup. Android only tolerates one in-flight request
/// per activity, so issuing both concurrently makes the second one fail — which
/// looked like a spuriously denied permission.
class PermissionCoordinator {
  PermissionCoordinator._();

  static Future<void> _queue = Future.value();

  static Future<T> serialize<T>(
    String label,
    Future<T> Function() request,
    T fallback,
  ) {
    final completer = Completer<T>();

    _queue = _queue.then((_) async {
      try {
        completer.complete(await request());
      } catch (e) {
        debugPrint('PermissionCoordinator: $label failed: $e');
        completer.complete(fallback);
      }
    });

    return completer.future;
  }
}
