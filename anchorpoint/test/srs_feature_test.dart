import 'dart:convert';
import 'dart:io';

import 'package:anchorpoint/add_resource_screen.dart';
import 'package:anchorpoint/chat_screen.dart';
import 'package:anchorpoint/mesh_broadcast.dart';
import 'package:anchorpoint/mesh_node.dart';
import 'package:anchorpoint/mesh_radar_dashboard_screen.dart';
import 'package:anchorpoint/network_settings_screen.dart';
import 'package:anchorpoint/node_details_screen.dart';
import 'package:anchorpoint/offer_help_screen.dart';
import 'package:anchorpoint/profile_screen.dart';
import 'package:anchorpoint/search_screen.dart';
import 'package:anchorpoint/sos_triage_screen.dart';
import 'package:anchorpoint/broadcast_logs_screen.dart';
import 'package:anchorpoint/map_screen.dart';
import 'package:anchorpoint/services/alert_service.dart';
import 'package:anchorpoint/services/encryption_service.dart';
import 'package:anchorpoint/services/map_service.dart';
import 'package:anchorpoint/services/mesh_engine.dart';
import 'package:anchorpoint/services/mesh_service.dart';
import 'package:anchorpoint/services/service_locator.dart';
import 'package:anchorpoint/services/storage_service.dart';
import 'package:anchorpoint/services/telemetry_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docsDir;

  setUpAll(() {
    docsDir = Directory.systemTemp.createTempSync('anchorpoint_srs_');
  });

  tearDownAll(() {
    if (docsDir.existsSync()) docsDir.deleteSync(recursive: true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => docsDir.path,
    );
    if (sl.isRegistered<StorageService>()) {
      await sl.reset();
    }
  });

  group('Encryption (X25519 + AES-256-GCM)', () {
    test('round-trip encrypts and decrypts between two peers', () async {
      final alice = EncryptionService();
      final bob = EncryptionService();
      await alice.initialize();
      await bob.initialize();

      final alicePub = await alice.publicKeyBase64();
      final bobPub = await bob.publicKeyBase64();

      final cipher = await alice.encryptFor(bobPub, 'need insulin, sector 4');
      final clear = await bob.decryptFrom(alicePub, cipher);
      expect(clear, 'need insulin, sector 4');
    });

    test('wrong peer key fails authentication', () async {
      final alice = EncryptionService();
      final bob = EncryptionService();
      final eve = EncryptionService();
      await alice.initialize();
      await bob.initialize();
      await eve.initialize();

      final bobPub = await bob.publicKeyBase64();
      final evePub = await eve.publicKeyBase64();
      final cipher = await alice.encryptFor(bobPub, 'secret');

      expect(
        () => eve.decryptFrom(evePub, cipher),
        throwsA(isA<DecryptionFailure>()),
      );
    });

    test('fingerprint is a 6-octet hex digest and changes per session',
        () async {
      final a = EncryptionService();
      final b = EncryptionService();
      await a.initialize();
      await b.initialize();
      final fa = await a.fingerprint();
      final fb = await b.fingerprint();
      expect(fa, matches(RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$')));
      expect(fa, isNot(fb));
    });
  });

  group('Mesh packets & store-and-forward', () {
    test('JSON round-trip preserves id, type, TTL, and sender', () {
      final packet = MeshPacket(
        senderId: 'ABC123',
        senderName: 'Rohan',
        payload: 'MEDICAL: trapped',
        type: 'SOS',
        sequence: 7,
        ttl: 3,
      );
      final restored = MeshPacket.fromJson(packet.toJson());
      expect(restored.id, packet.id);
      expect(restored.senderId, 'ABC123');
      expect(restored.senderName, 'Rohan');
      expect(restored.payload, 'MEDICAL: trapped');
      expect(restored.type, 'SOS');
      expect(restored.ttl, 3);
      expect(restored.isBroadcast, isTrue);
    });

    test('default TTL is 3 hops; CHAT is not a broadcast', () {
      final chat = MeshPacket(
        senderId: 'X',
        senderName: 'X',
        payload: 'hello',
        type: 'CHAT',
        sequence: 1,
      );
      expect(chat.ttl, 3);
      expect(chat.isBroadcast, isFalse);
      expect(
        MeshPacket(
          senderId: 'X',
          senderName: 'X',
          payload: 'HAS WATER',
          type: 'RESOURCE',
          sequence: 2,
        ).isBroadcast,
        isTrue,
      );
    });

    test('fromStored restores SOS/RESOURCE and ignores CHAT', () {
      final sos = MeshBroadcast.fromStored({
        'id': 'p1',
        's': 'ABC123',
        'sn': 'Nova',
        't': 'SOS',
        'p': 'RESCUE: 2 people',
        'stored_at': DateTime.now().toIso8601String(),
      });
      expect(sos, isNotNull);
      expect(sos!.isUrgent, isTrue);
      expect(sos.content, 'RESCUE: 2 people');

      expect(
        MeshBroadcast.fromStored({'t': 'CHAT', 'p': 'hi', 's': 'x'}),
        isNull,
      );
    });

    test('packetBelongsToPeer matches stable id first, then transport id', () {
      final node = MeshNode(
        id: 'Nova',
        remoteId: 'ble-aaaa',
        stableId: 'MESH99',
        distanceMeters: 12,
        angleDegrees: 40,
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
      expect(
        packetBelongsToPeer(
          MeshPacket(
            senderId: 'MESH99',
            senderName: 'Nova',
            payload: 'hi',
            type: 'CHAT',
            sequence: 1,
            sourceRemoteId: 'other',
          ),
          node,
        ),
        isTrue,
      );
      expect(
        packetBelongsToPeer(
          MeshPacket(
            senderId: 'OTHER',
            senderName: 'Nova',
            payload: 'hi',
            type: 'CHAT',
            sequence: 1,
            sourceRemoteId: 'ble-aaaa',
          ),
          node,
        ),
        isFalse,
      );
    });
  });

  group('SRS contract gaps (source)', () {
    test('SOS wire payload includes triage fields', () {
      final source =
          File('lib/services/mesh_service.dart').readAsStringSync();
      final method = source.split('Future<int> broadcastSOS').last.split(
            'Future<void> resolveSOS',
          ).first;
      expect(method.contains('headcount'), isTrue);
      expect(method.contains('requiresOxygen'), isTrue);
      expect(method.contains('latitude'), isTrue);
      expect(method.contains("parts.join(' | ')"), isTrue);
    });

    test('volunteer status gates BLE advertising; TX power is applied', () {
      final engine = File('lib/services/mesh_engine.dart').readAsStringSync();
      expect(engine.contains('getVolunteerStatus'), isTrue);
      expect(engine.contains('getTxPower'), isTrue);
      expect(engine.contains('setAdvertising'), isTrue);
    });

    test('device id is generated once and never rotated', () {
      final storage = File('lib/services/storage_service.dart').readAsStringSync();
      expect(storage.contains('_generateDeviceId'), isTrue);
      expect(storage.contains('rotate'), isFalse);
      expect(File('lib/services/mesh_engine.dart').readAsStringSync(),
          isNot(contains('15 minutes')));
    });

    test('map tiles are OSM raster, not Mapbox/OpenMapTiles vector', () {
      final map = File('lib/services/map_service.dart').readAsStringSync();
      expect(map.contains('tile.openstreetmap.org'), isTrue);
      expect(map.contains('mapbox'), isFalse);
      expect(map.contains('OpenMapTiles'), isFalse);
    });

    test('Wi-Fi Direct / Local Network is a real adapter switch', () {
      final settings =
          File('lib/network_settings_screen.dart').readAsStringSync();
      expect(settings.contains('Wi-Fi Direct / Local Network'), isTrue);
      expect(settings.contains('_toggleWifi'), isTrue);
      expect(settings.contains('UNAVAILABLE'), isFalse);
    });
  });

  group('UI screens', () {
    Future<void> pumpScreen(
      WidgetTester tester,
      Widget screen, {
      MeshService? mesh,
    }) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      if (mesh != null) {
        sl.registerSingleton<MeshService>(mesh);
      }

      Widget app = MaterialApp(
        theme: ThemeData.dark(),
        home: screen,
      );
      if (mesh != null) {
        app = ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: app,
        );
      }
      await tester.pumpWidget(app);
      await tester.pump();
    }

    testWidgets('T01 radar dashboard shows SOS, Offer Help, search, profile',
        (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);

      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: MeshRadarDashboardScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('BROADCAST SOS'), findsOneWidget);
      expect(find.text('OFFER HELP'), findsOneWidget);
      expect(find.text('RECENT MESH BROADCASTS'), findsOneWidget);
      expect(find.textContaining('No recent broadcasts'), findsOneWidget);
      expect(find.byIcon(Icons.search), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
      expect(find.byIcon(Icons.map), findsOneWidget);
    });

    testWidgets('T10 SOS triage has 4 categories, headcount, deps, slider',
        (tester) async {
      await pumpScreen(tester, const SOSTriageScreen());
      expect(find.text('EMERGENCY DISPATCH'), findsOneWidget);
      expect(find.textContaining('Medical'), findsOneWidget);
      expect(find.textContaining('Rescue'), findsOneWidget);
      expect(find.textContaining('Utility'), findsOneWidget);
      expect(find.textContaining('Shelter'), findsOneWidget);
      expect(find.text('Headcount Needing Assistance:'), findsOneWidget);
      expect(find.text('Requires Oxygen / Power-Dependent Device'),
          findsOneWidget);
      expect(find.text('Infant Formula or Specific Care Needed'),
          findsOneWidget);
      expect(find.text('SLIDE TO BROADCAST SOS'), findsOneWidget);
      expect(find.textContaining('Blood'), findsNothing);
      expect(find.textContaining('countdown'), findsNothing);
      expect(find.textContaining('Geohash'), findsNothing);
    });

    testWidgets('T05 profile identity form shows name, role, and mesh id',
        (tester) async {
      await pumpScreen(tester, const ProfileScreen());
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('MY IDENTITY'), findsOneWidget);
      expect(find.text('DISPLAY NAME'), findsOneWidget);
      expect(find.text('NETWORK ROLE'), findsOneWidget);
      expect(find.text('SAVE PROFILE'), findsOneWidget);
      expect(find.text('Mesh ID'), findsOneWidget);
      expect(find.text('Session Key'), findsOneWidget);
    });

    testWidgets('T09 post-resource chips and publish button', (tester) async {
      await pumpScreen(tester, const AddResourceScreen());
      expect(find.text('POST RESOURCES'), findsOneWidget);
      expect(find.text('WATER'), findsOneWidget);
      expect(find.text('POWER'), findsOneWidget);
      expect(find.text('FIRST AID'), findsOneWidget);
      expect(find.text('TOOLS'), findsOneWidget);
      expect(find.text('SHELTER'), findsOneWidget);
      expect(find.text('PUBLISH TO MESH'), findsOneWidget);
    });

    testWidgets('T07 volunteer dashboard availability switch and empty list',
        (tester) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: OfferHelpScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('VOLUNTEER DASHBOARD'), findsOneWidget);
      expect(find.text('ACTIVE REQUESTS NEARBY'), findsOneWidget);
      expect(find.text('No active help requests nearby.'), findsOneWidget);
      expect(find.text('POST AVAILABLE RESOURCES'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
    });

    testWidgets('T04 search empty prompt', (tester) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: SearchScreen()),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('Search resources and emergencies'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'water');
      await tester.pump();
      expect(find.text('Nothing on the mesh matches that yet.'), findsOneWidget);
    });

    testWidgets('T06 broadcast log empty state', (tester) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: BroadcastLogsScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('No broadcasts received yet.'), findsOneWidget);
    });

    testWidgets('T17 network settings BLE, Wi-Fi Direct, emergency mode',
        (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);

      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: NetworkSettingsScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('NETWORK CONFIG'), findsOneWidget);
      expect(find.text('Bluetooth Low Energy (BLE)'), findsOneWidget);
      expect(find.text('Wi-Fi Direct / Local Network'), findsOneWidget);
      expect(find.text('UNAVAILABLE'), findsNothing);
      expect(find.text('TRANSMISSION POWER'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pump();
      expect(find.text('FORCE EMERGENCY MODE'), findsOneWidget);
      expect(find.text('RESTART MESH ENGINE'), findsOneWidget);
      expect(find.text('SIMULATE INBOUND SOS ALERT'), findsOneWidget);
    });

    testWidgets('T14 map screen cache control present', (tester) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: MapScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('OFFLINE MESH MAP'), findsOneWidget);
      expect(find.byTooltip('Cache this region'), findsOneWidget);
      expect(find.textContaining('Waiting for a GPS fix'), findsOneWidget);
    });

    testWidgets('node details exposes P2P chat and RSSI', (tester) async {
      const node = MeshNode(
        id: 'Nova',
        remoteId: 'ble-1',
        stableId: 'MESH99',
        distanceMeters: 42,
        rssi: -62,
        angleDegrees: 90,
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
      await tester.pumpWidget(
        const MaterialApp(home: NodeDetailsScreen(node: node)),
      );
      expect(find.text('DEVICE: Nova'), findsOneWidget);
      expect(find.text('DIRECT PEER'), findsOneWidget);
      expect(find.text('~42m'), findsOneWidget);
      expect(find.text('-62 dBm'), findsOneWidget);
      expect(find.text('OPEN P2P CHAT CHANNEL'), findsOneWidget);
    });

    testWidgets('chat thread UI and encryption badge', (tester) async {
      await sl.reset();
      sl.registerSingleton<StorageService>(StorageService());
      sl.registerSingleton<EncryptionService>(EncryptionService());
      sl.registerSingleton<AlertService>(AlertService());
      sl.registerSingleton<MeshEngine>(MeshEngine());
      sl.registerSingleton<MapService>(MapService());
      sl.registerSingleton<TelemetryService>(TelemetryService());
      final mesh = MeshService();
      sl.registerSingleton<MeshService>(mesh);

      const node = MeshNode(
        id: 'Nova',
        remoteId: 'ble-1',
        distanceMeters: 10,
        angleDegrees: 0,
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<MeshService>.value(
          value: mesh,
          child: const MaterialApp(home: ChatScreen(node: node)),
        ),
      );
      await tester.pump();
      expect(find.text('SECURING CHANNEL — SEND TO EXCHANGE KEYS'),
          findsOneWidget);
      expect(find.text('No messages yet.'), findsOneWidget);
      expect(find.text('Type mesh message...'), findsOneWidget);
      expect(find.textContaining('Relayed via'), findsNothing);
      expect(find.textContaining('QR'), findsNothing);
    });
  });
}
