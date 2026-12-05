import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recircle/providers/app_state.dart';
import 'package:recircle/screens/rewards_screen.dart';

void main() {
  testWidgets('rewards stay clearly unavailable without a backend ledger', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: RewardsScreen(appState: AppState())),
    );

    expect(find.text('Rewards are coming soon'), findsOneWidget);
    expect(
      find.textContaining('persistent rewards balance or ledger'),
      findsOneWidget,
    );
    expect(find.textContaining('Balance'), findsNothing);
    expect(find.textContaining('Redeem'), findsNothing);
    expect(find.textContaining('points available'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
