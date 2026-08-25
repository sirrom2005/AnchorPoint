import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

import 'mesh_radar_dashboard_screen.dart';
import 'services/alert_service.dart';
import 'services/telemetry_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';
import 'services/storage_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // 1. Initialize Service Locator (DI)
  await setupServiceLocator();
  
  // 2. Initialize Background Mesh Listener
  await initializeBackgroundService();
  
  runApp(const AnchorPointApp());
}

Future<void> initializeBackgroundService() async {
  final service = FlutterBackgroundService();
  
  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: true,
      isForegroundMode: true,
      notificationChannelId: 'anchorpoint_mesh',
      initialNotificationTitle: 'AnchorPoint Mesh Active',
      initialNotificationContent: 'Monitoring nearby SOS signals...',
      foregroundServiceNotificationId: 888,
    ),
    iosConfiguration: IosConfiguration(
      autoStart: true,
      onForeground: onStart,
      onBackground: onIosBackground,
    ),
  );
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  // Use a separate setup for background isolation if needed
  // For now, keep mesh engine alive
  print('AnchorPoint Background Mesh Service Started');
  
  // Minimal background task: Listen for critical mesh packets
  // In a real app, you'd re-initialize a headless MeshEngine here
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
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    sl<TelemetryService>().initialize();
    sl<AlertService>().sosAlerts.listen((sosData) {
      _showGlobalSOSAlert(sosData);
    });
  }

  void _showGlobalSOSAlert(Map<String, dynamic> sosData) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = navigatorKey.currentContext;
      if (context == null) return;

      showGeneralDialog(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'SOS',
        barrierColor: Colors.black.withValues(alpha: 0.9),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, anim1, anim2) {
          return _SOSAlertOverlay(sosData: sosData);
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => sl<MeshService>()),
        // Other global state if needed
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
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
        home: const MeshRadarDashboardScreen(),
      ),
    );
  }
}

class _SOSAlertOverlay extends StatelessWidget {
  final Map<String, dynamic> sosData;
  const _SOSAlertOverlay({required this.sosData});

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
                  'FROM: ${sosData['nodeId']}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Text(
                  'TYPE: ${sosData['category']}',
                  style: const TextStyle(fontSize: 16, color: Colors.grey),
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: Text(
                    sosData['message'],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, fontStyle: FontStyle.italic),
                  ),
                ),
                const SizedBox(height: 60),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFF3344),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 50, vertical: 15),
                  ),
                  onPressed: () {
                    sl<AlertService>().stopAlert();
                    Navigator.pop(context);
                  },
                  child: const Text('ACKNOWLEDGE & STOP ALARM', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}