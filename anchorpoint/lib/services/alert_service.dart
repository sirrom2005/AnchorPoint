import 'dart:async';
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

  void triggerSOSAlert(Map<String, dynamic> sosData) async {
    // 1. Log the alert
    print('🚨 INBOUND SOS ALERT: ${sosData['nodeId']}');

    // 2. Trigger UI overlay
    _sosAlertController.add(sosData);

    // 3. Vibration pattern (SOS in Morse: ... --- ...)
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(
        pattern: [500, 200, 200, 200, 200, 200, 500, 500, 200, 500, 200, 500, 500, 200, 200, 200, 200, 200],
        intensities: [0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255],
      );
    }

    // 4. Audio Alert (Mock siren)
    // Note: In a real app, you'd bundle a siren.mp3 in assets.
    // For now, we'll just use a system beep if available or silent mock.
    try {
      await _audioPlayer.play(AssetSource('siren.mp3'), volume: 1.0);
    } catch (e) {
      print('Audio playback failed (missing asset): $e');
    }
  }

  void stopAlert() {
    _audioPlayer.stop();
    Vibration.cancel();
  }
}