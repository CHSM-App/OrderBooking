// How a shop pays an order (screens/payment_sheet.dart): a Credit row takes
// whatever is not paid and sends nothing; without one the methods must add
// up to what is due.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/screens/payment_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('credit: nothing to send, nothing to check', () {
    final d = PaymentDraft();
    expect(d.problem(500), isNull);
    expect(d.json, isEmpty);
  });

  test('paid in full: no credit row, so the methods must add up', () {
    final d = PaymentDraft();
    d.tenders.first
      ..mode = 'cash'
      ..amount.text = '1156.40';
    expect(d.json, [
      {'mode': 'cash', 'amount': 1156.4},
    ]);
    expect(d.problem(1156.4), isNull);
    d.tenders.first.amount.text = '1000';
    expect(d.problem(1156.4), contains('add up'));
    d.tenders.first.amount.text = '1200';
    expect(d.problem(1156.4), contains('more than'));
  });

  test('split: methods add up, with the reference kept', () {
    final d = PaymentDraft();
    d.tenders.first
      ..mode = 'cash'
      ..amount.text = '600';
    d.tenders.add(TenderDraft('upi')
      ..amount.text = '400'
      ..reference.text = 'UTR42');
    expect(d.problem(1000), isNull);
    expect(d.total, 1000);
    expect(d.json.last, {'mode': 'upi', 'amount': 400.0, 'reference': 'UTR42'});
  });

  test('part payment: a credit row takes the rest', () {
    final d = PaymentDraft();
    d.tenders.first
      ..mode = 'cash'
      ..amount.text = '250.50';
    d.tenders.add(TenderDraft('credit')..amount.text = '999');
    expect(d.problem(1000), isNull);
    expect(d.total, 250.5);
    expect(d.json.single['amount'], 250.5);
  });

  test("an invoice's balance due: its total less the payments for its order", () {
    Invoice inv(List<double> paid) => Invoice.fromJson({
          'invoice_id': 1, 'invoice_no': 'INV/26/0001', 'invoice_date': '2026-12-26', 'shop_id': 1,
          'supply_type': 'B2C', 'taxable_amount': 1000.1, 'cgst': 0, 'sgst': 0, 'igst': 0, 'total': 1000.1,
          'status': 'active', 'client_order_id': 'ord-1',
          'payments': [
            for (final p in paid)
              {'receipt_id': 1, 'receipt_no': 'RCPT/26/0001', 'receipt_date': '2026-12-26', 'shop_id': 1, 'total': p,
               'tenders': [{'mode': 'cash', 'amount': p}]},
          ],
        });
    expect(inv([]).due, 1000.1);
    expect(inv([400, 600]).due, closeTo(0.1, 1e-9));
    expect(inv([400.05, 600.05]).due, 0, reason: 'paid to the paisa');
    expect(inv([1200]).due, 0, reason: 'overpaid: nothing due');
    expect(inv([400]).payments.single.tenders.single, isA<ReceiptTender>());
  });

  test('modes: most used first, unused keep their order, zero rows not counted', () async {
    SharedPreferences.setMockInitialValues({});
    await ModeUsage.record([TenderDraft('upi')..amount.text = '10', TenderDraft('card')]);
    await ModeUsage.record([TenderDraft('upi')..amount.text = '5']);
    await ModeUsage.record([TenderDraft('credit')]);
    expect(ModeUsage.sorted({'credit': 'Credit', ...tenderModes}).map((e) => e.key),
        ['upi', 'credit', 'cash', 'card', 'cheque', 'bank', 'other']);
  });

  testWidgets('the payment sheet opens paid in full by the first mode, not on Credit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    List<Map<String, dynamic>>? sent;
    // In a ProviderScope, as in the app: a UPI row reads the company's UPI ID.
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => sent = await showPaymentSheet(context, title: 'Pay', summary: '', due: 250, action: 'Save'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // The list's first mode: this phone's most used (another test here made it UPI), else Cash.
    final first = ModeUsage.sorted(tenderModes).first;
    expect(find.text(first.value), findsOneWidget);
    expect(find.text('Credit'), findsNothing);
    expect(find.text('250.00'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent, [
      {'mode': first.key, 'amount': 250.0},
    ]);
  });
}
