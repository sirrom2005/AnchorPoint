import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

import 'mesh_radar_dashboard_screen.dart';
import 'services/alert_service.dart';
import 'services/telemetry_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AnchorPointApp());
}

Future<void> initializeBackgroundService() async {
  if (kIsWeb) return;
  // The isolate does not host the mesh radio. Starting it on iOS only delays
  // launch and trips BGTaskScheduler errors.
  if (defaultTargetPlatform == TargetPlatform.iOS) return;

  try {
    final service = FlutterBackgroundService();
    await service
        .configure(
          androidConfiguration: AndroidConfiguration(
            onStart: onStart,
            autoStart: true,
            isForegroundMode: true,
            // Must match AnchorPointApplication.MESH_NOTIFICATION_CHANNEL_ID.
            notificationChannelId: 'anchorpoint_mesh',
            initialNotificationTitle: 'AnchorPoint',
            initialNotificationContent:
                'Keeping AnchorPoint ready. Open the app to scan the mesh.',
            foregroundServiceNotificationId: 888,
            foregroundServiceTypes: const [AndroidForegroundType.connectedDevice],
          ),
          iosConfiguration: IosConfiguration(
            autoStart: false,
            onForeground: onStart,
            onBackground: onIosBackground,
          ),
        )
        .timeout(const Duration(seconds: 4));
  } catch (e) {
    debugPrint('AnchorPoint: background service configure skipped: $e');
  }
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  // Runs in a separate isolate with no access to the foreground service
  // locator. A headless MeshEngine would need its own DI setup and BLE
  // permissions handling; until then this only keeps the process alive.
  debugPrint('AnchorPoint: background service started');
}

@pragma('vm:entry-point')
bool onIosBackground(ServiceInstance service) {
  return true;
}

class AnchorPointApp extends StatefulWidget {
  const AnchorPointApp({super.key});

  @override
  State<AnchorPointApp> createState() => _AnchorPointAppState();
}

class _AnchorPointAppState extends State<AnchorPointApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  StreamSubscription<SOSAlert>? _alertSubscription;
  bool _alertVisible = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  Future<void> _boot() async {
    await setupServiceLocator();
    sl<TelemetryService>().initialize();
    _alertSubscription = sl<AlertService>().sosAlerts.listen(_showGlobalSOSAlert);
    unawaited(initializeBackgroundService());
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    _alertSubscription?.cancel();
    super.dispose();
  }

  void _showGlobalSOSAlert(SOSAlert alert) {
    // A burst of relayed emergencies must not stack a dialog per packet.
    if (_alertVisible) return;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final context = _navigatorKey.currentContext;
      if (context == null) return;

      _alertVisible = true;
      await showGeneralDialog(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'SOS',
        barrierColor: Colors.black.withValues(alpha: 0.9),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, _, _) => _SOSAlertOverlay(alert: alert),
      );
      _alertVisible = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'AnchorPoint Mesh Network',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0E14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFF3344),
          secondary: Color(0xFF00E676),
          surface: Color(0xFF121820),
        ),
      ),
      home: _ready
          ? const MeshRadarDashboardScreen()
          : const _StartupSplash(),
    );

    if (!_ready) return app;

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<MeshService>.value(value: sl<MeshService>()),
      ],
      child: app,
    );
  }
}

class _StartupSplash extends StatelessWidget {
  const _StartupSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF0A0E14),
      body: Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image(
                image: AssetImage('assets/branding/splash.png'),
                fit: BoxFit.contain,
              ),
              SizedBox(height: 28),
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SOSAlertOverlay extends StatelessWidget {
  final SOSAlert alert;
  const _SOSAlertOverlay({required this.alert});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFFF3344), width: 8),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 100, color: Color(0xFFFF3344)),
                  const SizedBox(height: 20),
                  const Text(
                    'INBOUND SOS SIGNAL',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFFFF3344)),
                  ),
                  const SizedBox(height: 40),
                  Text(
                    'FROM: ${alert.senderName}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'TYPE: ${alert.category}',
                    style: const TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                  if (alert.message.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 40),
                      child: Text(
                        alert.message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16, fontStyle: FontStyle.italic),
                      ),
                    ),
                  ],
                  const SizedBox(height: 60),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF3344),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                      ),
                      onPressed: () {
                        sl<AlertService>().stopAlert();
                        Navigator.pop(context);
                      },
                      child: const Text(
                        'ACKNOWLEDGE & STOP ALARM',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
