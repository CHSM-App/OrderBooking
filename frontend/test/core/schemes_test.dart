// The same cases as backend/test/unit/schemes.test.js: keep the two in step.
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/schemes.dart';

const date = '2026-12-24';

SchemeLine line({int productId = 7, int? subItemId = 1, int quantity = 10, int looseQty = 0, int? qtyPerBox = 12,
        num price = 100, num discountPct = 0, num discountAmount = 0}) =>
    SchemeLine(
      productId: productId,
      subItemId: subItemId,
      quantity: quantity,
      looseQty: looseQty,
      qtyPerBox: qtyPerBox,
      price: price,
      discountPct: discountPct,
      discountAmount: discountAmount,
    );

Scheme scheme(String kind,
        {int schemeId = 1,
        int? productId,
        int? subItemId = 1,
        int? buyQty,
        int? freeSubItemId,
        int? freeQty,
        List<SchemeSlab> slabs = const [],
        num? amount,
        int? regionId,
        int? outletType,
        String startsOn = '2026-12-01',
        String? endsOn}) =>
    Scheme(
      schemeId: schemeId,
      name: 'S',
      kind: kind,
      productId: productId,
      subItemId: subItemId,
      buyQty: buyQty,
      freeSubItemId: freeSubItemId,
      freeQty: freeQty,
      slabs: slabs,
      amount: amount,
      regionId: regionId,
      outletType: outletType,
      startsOn: startsOn,
      endsOn: endsOn,
    );

SchemeResult run(List<SchemeLine> lines, List<Scheme> schemes,
        {num orderPct = 0, num orderAmount = 0, Map<int, FreeUnit> units = const {}}) =>
    applySchemes(lines, schemes,
        date: date, regionId: 1, outletType: 1, units: units, orderDiscountPct: orderPct, orderDiscountAmount: orderAmount);

void main() {
  test('no scheme: lines and the typed order discount stay', () {
    final r = run([line(discountPct: 5)], [], orderAmount: 20);
    expect(r.lines[0].discountPct, 5);
    expect(r.lines[0].schemeId, isNull);
    expect([r.orderDiscountPct, r.orderDiscountAmount], [0, 20]);
    expect(r.applied, isEmpty);
  });

  test('qty slab: the highest slab reached; part boxes count; below the first slab the typed discount stays', () {
    final s = scheme('qty_pct', slabs: const [SchemeSlab(10, 2), SchemeSlab(20, 3)]);
    expect(run([line(quantity: 25)], [s]).lines[0].discountPct, 3);
    expect(run([line(quantity: 10)], [s]).lines[0].discountPct, 2);
    final short = run([line(quantity: 9, looseQty: 11, discountAmount: 4)], [s]).lines[0];
    expect([short.discountPct, short.discountAmount, short.schemeId], [0, 4, null]);
    final typed = run([line(quantity: 10, discountAmount: 50)], [s]).lines[0];
    expect([typed.discountPct, typed.discountAmount, typed.schemeId], [2, 0, 1]);
  });

  test('per box: whole boxes only, any unit of the product', () {
    final s = scheme('per_box', subItemId: null, productId: 7, amount: 5);
    final l = run([line(subItemId: 9, quantity: 3, looseQty: 6)], [s]).lines[0];
    expect([l.discountAmount, l.discountPct, l.schemeId], [15, 0, 1]);
  });

  test('two line schemes: the one worth more wins', () {
    final pct = scheme('qty_pct', schemeId: 1, slabs: const [SchemeSlab(1, 2)]);
    final box = scheme('per_box', schemeId: 2, amount: 5);
    expect(run([line()], [pct, box]).lines[0].schemeId, 2);
    final tie = scheme('per_box', schemeId: 3, amount: 2);
    expect(run([line()], [tie, pct]).lines[0].schemeId, 1);
  });

  test('free goods: whole sets, same unit or another; a missing free unit adds nothing', () {
    final same = scheme('free', buyQty: 10, freeQty: 1);
    final r = run([line(quantity: 25)], [same]);
    expect(r.lines.length, 2);
    final f = r.lines[1];
    expect([f.productId, f.subItemId, f.quantity, f.looseQty, f.qtyPerBox, f.price, f.schemeId, f.free], [7, 1, 2, 0, 12, 0, 1, true]);
    expect(run([line(quantity: 9, looseQty: 11)], [same]).lines.length, 1);

    final other = scheme('free', buyQty: 5, freeSubItemId: 4, freeQty: 3);
    final r2 = run([line(quantity: 10)], [other], units: {4: const FreeUnit(8, null)});
    expect([r2.lines[1].productId, r2.lines[1].subItemId, r2.lines[1].quantity, r2.lines[1].qtyPerBox], [8, 4, 6, null]);
    expect(run([line(quantity: 10)], [other]).lines.length, 1);
  });

  test('free goods: a price-0 line (given free by hand) earns nothing', () {
    final same = scheme('free', buyQty: 10, freeQty: 1);
    final r = run([line(quantity: 25, price: 0)], [same]);
    expect(r.lines.length, 1);
    expect(r.applied, isEmpty);
  });

  test('order value slab: on gross before discounts, replaces the typed order discount', () {
    final s = scheme('value_pct', subItemId: null, slabs: const [SchemeSlab(1000, 1), SchemeSlab(5000, 2.5)]);
    final r = run([line(quantity: 60, discountPct: 10)], [s], orderAmount: 100);
    expect([r.orderDiscountPct, r.orderDiscountAmount], [2.5, 0]);
    final r2 = run([line(quantity: 5)], [s], orderAmount: 100);
    expect([r2.orderDiscountPct, r2.orderDiscountAmount], [0, 100]);
  });

  test('dates, region and outlet type limit a scheme', () {
    const slabs = [SchemeSlab(1, 2)];
    for (final s in [
      scheme('qty_pct', slabs: slabs, endsOn: '2026-12-23'),
      scheme('qty_pct', slabs: slabs, startsOn: '2026-12-25'),
      scheme('qty_pct', slabs: slabs, regionId: 2),
      scheme('qty_pct', slabs: slabs, outletType: 2),
    ]) {
      expect(run([line()], [s]).lines[0].schemeId, isNull);
    }
    expect(run([line()], [scheme('qty_pct', slabs: slabs, regionId: 1, outletType: 1, endsOn: date)]).lines[0].schemeId, 1);
  });

  test('with the money engine: the discount goes before GST; a free line is 0', () {
    final s1 = scheme('qty_pct', schemeId: 1, slabs: const [SchemeSlab(10, 2)]);
    final s2 = scheme('free', schemeId: 2, buyQty: 10, freeQty: 1);
    final r = run([line()], [s1, s2]);
    final p = priceOrder([for (final l in r.lines) moneyLineOf(l, taxRate: 18)],
        gst: true, discountPct: r.orderDiscountPct, discountAmount: r.orderDiscountAmount);
    expect([p.lines[0].taxable, p.lines[0].tax, p.lines[1].total], [98000, 17640, 0]);
    expect(p.total, 115640);
    expect(r.applied.map((a) => a.schemeId), [1, 2]);
  });
}
