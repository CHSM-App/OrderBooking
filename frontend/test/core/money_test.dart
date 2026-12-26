// Runs the backend's money cases (backend/test/unit/money_cases.json) through
// the Dart mirror: if this passes, app and server price an order identically.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/money.dart';

void main() {
  final cases = jsonDecode(File('../backend/test/unit/money_cases.json').readAsStringSync()) as List;

  for (final c in cases.cast<Map<String, dynamic>>()) {
    test('money: ${c['name']}', () {
      final lines = [
        for (final l in (c['lines'] as List).cast<Map<String, dynamic>>())
          MoneyLine(
            price: l['price'] as num,
            quantity: l['quantity'] as int,
            looseQty: (l['loose_qty'] ?? 0) as int,
            qtyPerBox: l['qty_per_box'] as int?,
            discountPct: (l['discount_pct'] ?? 0) as num,
            discountAmount: (l['discount_amount'] ?? 0) as num,
            taxRate: l['tax_rate'] as num?,
            inclusive: (l['inclusive'] ?? false) as bool,
          ),
      ];
      final o = c['opts'] as Map<String, dynamic>;
      PricedOrder run() => priceOrder(lines,
          gst: (o['gst'] ?? false) as bool,
          discountPct: (o['discount_pct'] ?? 0) as num,
          discountAmount: (o['discount_amount'] ?? 0) as num);

      if (c['throws'] == true) {
        expect(run, throwsArgumentError);
        return;
      }
      final r = run();
      final e = c['expect'] as Map<String, dynamic>;
      expect({
        'lines': [
          for (final l in r.lines)
            {
              'units': l.units, 'gross': l.gross, 'line_discount': l.lineDiscount, 'order_discount': l.orderDiscount,
              'taxable': l.taxable, 'tax': l.tax, 'total': l.total,
            },
        ],
        'subtotal': r.subtotal, 'discount': r.discount, 'taxable': r.taxable, 'tax': r.tax, 'total': r.total,
      }, e);
    });
  }

  test('price-list price (same cases as money.test.js)', () {
    expect(listPrice(100, null, null), 100);
    expect(listPrice(100, -5, null), 95);
    expect(listPrice(99.99, 10, null), 109.99);
    expect(listPrice(100, 10, 80), 80);
    expect(listPrice(null, 10, null), isNull);
  });

  test('round-off to the nearest rupee, half up', () {
    expect(roundOff(12522, true), -22);
    expect(roundOff(12560, true), 40);
    expect(roundOff(12550, true), 50);
    expect(roundOff(12560, false), 0);
  });

  test('held for the next visit: asked minus given, in boxes + pieces', () {
    // Asked 10 box at 12/box, given 6 box + 6 pcs: 3 box + 6 pcs stay held.
    expect(heldOf(10, 0, 6, 6, 12), (quantity: 3, loose: 6));
    expect(heldOf(10, 0, 10, 0, 12), (quantity: 0, loose: 0));
    expect(heldOf(2, 5, 0, 7, 12), (quantity: 1, loose: 10));
    // Sold by the piece: a plain count.
    expect(heldOf(10, 0, 6, 0, null), (quantity: 4, loose: 0));
    // More given than asked is refused.
    expect(heldOf(10, 0, 10, 1, 12), isNull);
    expect(heldOf(5, 0, 6, 0, null), isNull);
  });
}
