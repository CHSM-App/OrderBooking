import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/screens/quick_actions.dart';

void main() {
  testWidgets('quick actions: a tap runs its task; large text on a small phone does not overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tapped = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 900), textScaler: TextScaler.linear(1.6)),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: QuickActionsGrid(accent: Colors.orange, actions: [
              for (final l in ['Take order', 'Collect payment', 'Orders to approve', 'My van stock', 'Staff attendance'])
                QuickAction(Icons.bolt, l, Colors.blue, () => tapped.add(l)),
            ]),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Collect payment'));
    expect(tapped, ['Collect payment']);
  });
}
