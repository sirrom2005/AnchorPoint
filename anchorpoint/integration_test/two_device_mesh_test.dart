import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:anchorpoint/main.dart' as app;
import 'package:anchorpoint/services/mesh_service.dart';
import 'package:anchorpoint/services/service_locator.dart';

Future<void> _pump(WidgetTester tester, int ms) async {
  await tester.pump(Duration(milliseconds: ms));
}

Future<bool> _waitFor(WidgetTester tester, Finder finder, {int seconds = 30}) async {
  for (var i = 0; i < seconds; i++) {
    await _pump(tester, 1000);
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('two-device BLE mesh: wait for peer, SOS, resource, chat', (tester) async {
    await app.main();

    // First frame can land before GetIt/mesh status; wait for the dashboard
    // rather than asserting BLE: ACTIVE at a fixed 3s (that failed on device
    // while the radio was still initializing / a permission sheet was up).
    var dashboard = false;
    for (var i = 0; i < 30; i++) {
      await _pump(tester, 1000);
      if (find.text('BROADCAST SOS').evaluate().isNotEmpty ||
          find.text('MARK SOS AS RESOLVED').evaluate().isNotEmpty) {
        dashboard = true;
        break;
      }
    }
    expect(dashboard, isTrue, reason: 'dashboard never appeared');

    final radioLive = await _waitFor(
      tester,
      find.textContaining('BLE: ACTIVE'),
      seconds: 45,
    );
    final sawPeerEarly = find.textContaining('NODE NEARBY').evaluate().isNotEmpty;
    expect(
      radioLive || sawPeerEarly,
      isTrue,
      reason: 'mesh radio never became active',
    );

    var sawPeer = sawPeerEarly;
    if (!sawPeer) {
      for (var i = 0; i < 30; i++) {
        await _pump(tester, 2000);
        if (find.textContaining('NODE NEARBY').evaluate().isNotEmpty) {
          sawPeer = true;
          break;
        }
      }
    }
    expect(sawPeer, isTrue, reason: 'peer node never appeared on radar');
    expect(find.textContaining('CONNECTED:'), findsOneWidget);

    final mesh = sl<MeshService>();
    expect(mesh.currentNodes, isNotEmpty);

    final peers = mesh.currentNodes.length;
    final sosPeers = await mesh.broadcastSOS({
      'category': 'MEDICAL',
      'notes': 'TWO-DEVICE TEST from iPhone',
    });
    await _pump(tester, 2500);
    expect(find.text('MARK SOS AS RESOLVED'), findsOneWidget);
    expect(sosPeers, greaterThanOrEqualTo(1));

    final resourcePeers = await mesh.broadcastResource({
      'type': 'WATER',
      'details': 'Two-device mesh resource ping',
    });
    expect(resourcePeers, greaterThanOrEqualTo(1));

    final node = mesh.currentNodes.first;
    final chat = await mesh.sendChatMessage(
      node.remoteId,
      'hello from iphone two-device test',
      sequence: 4242,
    );

    await _pump(tester, 4000);

    // ignore: avoid_print
    print('TWO_DEVICE_RESULT peers=$peers sosPeers=$sosPeers '
        'resourcePeers=$resourcePeers chatDelivered=${chat.delivered} '
        'chatEncrypted=${chat.encrypted} peer=${node.id}/${node.remoteId}');
  });
}
