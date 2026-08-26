import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:vibration/vibration.dart';

class SOSAlert {
  final String senderName;
  final String category;
  final String message;
  final DateTime receivedAt;

  SOSAlert({
    required this.senderName,
    required this.category,
    required this.message,
  }) : receivedAt = DateTime.now();
}

class AlertService {
  static final AlertService _instance = AlertService._internal();
  factory AlertService() => _instance;
  AlertService._internal();

  /// SOS in Morse: ... --- ...
  static const List<int> _sosPattern = [
    500, 200, 200, 200, 200, 200,
    500, 500, 200, 500, 200, 500,
    500, 200, 200, 200, 200, 200,
  ];

  final AudioPlayer _audioPlayer = AudioPlayer();
  final StreamController<SOSAlert> _sosAlertController =
      StreamController<SOSAlert>.broadcast();

  Stream<SOSAlert> get sosAlerts => _sosAlertController.stream;

  Timer? _vibrationTimer;
  bool _alarmActive = false;

  /// Raises an inbound emergency: notifies listeners and starts a continuous
  /// alarm that keeps running until the user acknowledges it.
  ///
  /// Only ever called for emergencies from *other* devices; a user broadcasting
  /// their own SOS gets a quiet in-page confirmation instead.
  void triggerSOSAlert({
    required String senderName,
    required String category,
    required String message,
    bool silent = false,
  }) {
    debugPrint('AlertService: SOS from $senderName ($category)');

    if (!_sosAlertController.isClosed) {
      _sosAlertController.add(SOSAlert(
        senderName: senderName,
        category: category,
        message: message,
      ));
    }

    if (silent || _alarmActive) return;
    _alarmActive = true;
    _startVibration();
    _startSiren();
  }

  Future<void> _startVibration() async {
    if (!await Vibration.hasVibrator()) return;

    if (!await Vibration.hasCustomVibrationsSupport()) {
      // iOS and older Android cannot run a pattern, so re-trigger on a timer.
      _vibrationTimer?.cancel();
      _vibrationTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        Vibration.vibrate(duration: 800);
      });
      Vibration.vibrate(duration: 800);
      return;
    }

    // repeat: 0 loops the pattern from the start until cancelled.
    Vibration.vibrate(pattern: _sosPattern, repeat: 0);
  }

  Future<void> _startSiren() async {
    try {
      await _audioPlayer.setReleaseMode(ReleaseMode.loop);
      await _audioPlayer.play(AssetSource('audio/siren.wav'), volume: 1.0);
    } catch (e) {
      debugPrint('AlertService: siren playback failed: $e');
    }
  }

  void stopAlert() {
    _alarmActive = false;
    _vibrationTimer?.cancel();
    _vibrationTimer = null;

    _audioPlayer.stop().catchError(
      (Object e) => debugPrint('AlertService: could not stop siren: $e'),
    );
    Vibration.cancel().catchError(
      (Object e) => debugPrint('AlertService: could not stop vibration: $e'),
    );
  }

  Future<void> dispose() async {
    stopAlert();
    await _audioPlayer.dispose();
    await _sosAlertController.close();
  }
}
