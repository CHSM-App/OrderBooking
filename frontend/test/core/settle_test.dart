// Runs the backend's settle cases (backend/test/unit/settle_cases.json)
// through the Dart mirror: app and server print the same settled bills.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/settle.dart';
import 'package:order_booking_app/domain/models/ledger.dart';

void main() {
  final cases = jsonDecode(File('../backend/test/unit/settle_cases.json').readAsStringSync()) as List;

  for (final c in cases.cast<Map<String, dynamic>>()) {
    test('settle: ${c['name']}', () {
      final r = settle([
        for (final e in (c['entries'] as List).cast<Map<String, dynamic>>())
          SettleEntry(no: e['no'] as String, date: e['date'] as String?, debit: e['debit'] as int, credit: e['credit'] as int),
      ], c['paid'] as int);
      expect({
        'previous': r.previous,
        'after': r.after,
        'rows': [for (final x in r.rows) {'no': x.no, 'date': x.date, 'bill': x.bill, 'paid': x.paid, 'due': x.due}],
      }, c['expect']);
    });
  }

  test('withSettlement: opening balance first, then the statement rows (rupees)', () {
    const s = ShopStatement(
      shop: {'shop_name': 'A', 'opening_balance_date': null},
      opening: 800,
      rows: [StatementRow(kind: 'invoice', id: 1, no: 'INV-1', date: '2026-01-05', debit: 1000, credit: 0, balance: 1800)],
      closing: 1800,
      balance: 1800,
    );
    const receipt = Receipt(receiptId: 0, receiptNo: 'R1', receiptDate: '2026-01-06', shopId: 1, total: 1000);
    final r = receipt.withSettlement(s);
    expect([r.previousBalance, r.balanceAfter, r.receiptNo, r.total], [1800, 800, 'R1', 1000]);
    expect([for (final b in r.settled) [b.no, b.date, b.bill, b.paid, b.due]], [
      ['Opening balance', null, 800, 800, 0],
      ['INV-1', '2026-01-05', 1000, 200, 800],
    ]);
  });
}
