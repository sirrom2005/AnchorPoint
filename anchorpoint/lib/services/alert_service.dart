import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:vibration/vibration.dart';

class AlertService {
  static final AlertService _instance = AlertService._internal();
  factory AlertService() => _instance;
  AlertService._internal();

  final AudioPlayer _audioPlayer = AudioPlayer();
  final StreamController<Map<String, dynamic>> _sosAlertController = 
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get sosAlerts => _sosAlertController.stream;

  void triggerSOSAlert(Map<String, dynamic> sosData, {bool silent = false}) async {
    // 1. Log the alert
    debugPrint('🚨 SOS ALERT: ${sosData['nodeId']}');

    // 2. Filter out self-broadcasts from the global UI stream
    if (sosData['nodeId'] != 'YOU') {
      _sosAlertController.add(sosData);
    }

    if (silent || sosData['nodeId'] == 'YOU') {
      debugPrint('AlertService: Silencing local haptics/audio for SOS.');
      return;
    }

    // 3. Vibration pattern (SOS in Morse: ... --- ...)
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(
        pattern: [500, 200, 200, 200, 200, 200, 500, 500, 200, 500, 200, 500, 500, 200, 200, 200, 200, 200],
        intensities: [0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255],
      );
    }

    // 4. Audio Alert (Mock siren)
    try {
      await _audioPlayer.play(AssetSource('siren.mp3'), volume: 1.0);
    } catch (e) {
      debugPrint('Audio playback failed (missing asset): $e');
    }
  }

  void stopAlert() {
    _audioPlayer.stop();
    Vibration.cancel();
  }
}