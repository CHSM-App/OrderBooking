import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/domain/repository/reports_repo.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/screens/daily_expenses_screen.dart';

class _FakeReports implements ReportsRepository {
  final added = <String>[];

  @override
  Future<Map<String, dynamic>> dailyExpenses({required bool office, String? from}) async => {
        'expenses': [
          {'expense_id': 1, 'expense_date': '2026-12-30', 'title': 'Toll', 'amount': 60, 'name': 'Asha Admin', 'by_owner': true},
        ],
        'titles': ['Petrol', 'Tea', 'Toll', 'Parking', 'Loading', 'Paan'],
      };

  @override
  Future<void> addDailyExpense({required bool office, required String title, required double amount, required String clientId}) async =>
      added.add('$title $amount');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  testWidgets('daily expense: five most used as tags, a tap fills the name, typing suggests the rest', (tester) async {
    final fake = _FakeReports();
    await tester.pumpWidget(ProviderScope(
      overrides: [reportsRepositoryProvider.overrideWithValue(fake)],
      child: const MaterialApp(home: DailyExpensesScreen(office: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Owner'), findsOneWidget, reason: "the owner's own entry is marked");

    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(5));
    expect(find.text('Paan'), findsNothing, reason: 'the sixth is no tag');

    final name = find.widgetWithText(TextField, 'Expense (e.g. Petrol)');
    await tester.tap(find.widgetWithText(ActionChip, 'Tea'));
    await tester.pump();
    expect(tester.widget<TextField>(name).controller!.text, 'Tea');

    await tester.enterText(name, 'pa');
    await tester.pumpAndSettle();
    expect(find.text('Paan'), findsOneWidget, reason: 'suggested as typed');
    await tester.enterText(name, 'xyz');
    await tester.pumpAndSettle();
    expect(find.text('Paan'), findsNothing);

    await tester.enterText(name, 'Paan');
    await tester.enterText(find.widgetWithText(TextField, 'Amount ₹'), '25.5');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();
    expect(fake.added, ['Paan 25.5']);
    expect(find.text('Save'), findsNothing, reason: 'the sheet closes');
  });
}
