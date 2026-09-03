import 'package:anchorpoint/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SRS screen walkthrough on a live device', (tester) async {
    app.main();
    await tester.pump();

    var ready = false;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(seconds: 1));
      for (final label in [
        'OK',
        'Allow',
        'Allow Once',
        'Allow While Using App',
        'Don’t Allow',
        "Don't Allow",
      ]) {
        final dialog = find.text(label);
        if (dialog.evaluate().isNotEmpty) {
          await tester.tap(dialog.first);
          await tester.pump(const Duration(milliseconds: 400));
        }
      }
      if (find.text('BROADCAST SOS').evaluate().isNotEmpty) {
        ready = true;
        break;
      }
    }
    expect(ready, isTrue, reason: 'Dashboard did not appear within 25s');

    expect(find.text('BROADCAST SOS'), findsOneWidget);
    expect(find.text('OFFER HELP'), findsOneWidget);
    expect(find.text('RECENT MESH BROADCASTS'), findsOneWidget);

    await tester.tap(find.text('BROADCAST SOS'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('EMERGENCY DISPATCH'), findsOneWidget);
    expect(find.textContaining('Medical'), findsOneWidget);
    expect(find.text('SLIDE TO BROADCAST SOS >>>'), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('OFFER HELP'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('VOLUNTEER DASHBOARD'), findsOneWidget);
    await tester.tap(find.text('POST AVAILABLE RESOURCES'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('PUBLISH TO MESH'), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byIcon(Icons.search));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.textContaining('Search resources and emergencies'),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('MY IDENTITY'), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byIcon(Icons.map));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('OFFLINE MESH MAP'), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.textContaining('BLE:'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('NETWORK CONFIG'), findsOneWidget);
    expect(find.text('UNAVAILABLE'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pump();
    await tester.tap(find.text('SIMULATE INBOUND SOS ALERT'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('INBOUND SOS SIGNAL'), findsOneWidget);
    await tester.tap(find.text('ACKNOWLEDGE & STOP ALARM'));
    await tester.pump(const Duration(seconds: 1));
  });
}
