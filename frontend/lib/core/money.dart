// The money engine, mirrored line for line from backend/src/lib/money.js
// (read that file's header for the rules). The order form shows these totals;
// the server recomputes with its copy and keeps its own. Both run the same
// cases: backend/test/unit/money_cases.json (test/core/money_test.dart here).
//
// Everything is integer paise. Dart's round() rounds .5 away from zero and
// JS Math.round rounds it up; every amount here is positive, so they agree.

const gstRates = [0, 0.25, 3, 5, 12, 18, 28, 40];

int toPaise(num rupees) => (rupees * 100).round();
double toRupees(int paise) => paise / 100;

int _pct(int paise, num percent) => (paise * percent / 100).round();

/// Spreads [total] paise over [weights] in proportion; the parts add up exactly.
List<int> spread(int total, List<int> weights) {
  final sum = weights.fold<int>(0, (a, b) => a + b);
  if (total == 0 || sum == 0) return List.filled(weights.length, 0);
  final exact = [for (final w in weights) total * w / sum];
  final parts = [for (final x in exact) x.floor()];
  var left = total - parts.fold<int>(0, (a, b) => a + b);
  final order = [for (var i = 0; i < exact.length; i++) i]
    ..sort((a, b) {
      final d = (exact[b] - exact[b].floor()).compareTo(exact[a] - exact[a].floor());
      return d != 0 ? d : a.compareTo(b);
    });
  for (var k = 0; left > 0; k++, left--) {
    parts[order[k]]++;
  }
  return parts;
}

/// One order line as the engine sees it. [price] and [discountAmount] in
/// rupees; [discountPct] a percentage. [taxRate] null = untaxed.
class MoneyLine {
  final num price;
  final int quantity;
  final int looseQty;
  final int? qtyPerBox;
  final num discountPct;
  final num discountAmount;
  final num? taxRate;
  final bool inclusive;

  const MoneyLine({
    required this.price,
    required this.quantity,
    this.looseQty = 0,
    this.qtyPerBox,
    this.discountPct = 0,
    this.discountAmount = 0,
    this.taxRate,
    this.inclusive = false,
  });
}

class PricedLine {
  final int units, gross, lineDiscount, orderDiscount, taxable, tax, total;
  const PricedLine(this.units, this.gross, this.lineDiscount, this.orderDiscount, this.taxable, this.tax, this.total);
}

class PricedOrder {
  final List<PricedLine> lines;
  final int subtotal, discount, taxable, tax, total;
  const PricedOrder(this.lines, this.subtotal, this.discount, this.taxable, this.tax, this.total);
}

/// Throws [ArgumentError] for loose pieces without a box size (the JS throws RangeError).
PricedOrder priceOrder(List<MoneyLine> lines, {bool gst = false, num discountPct = 0, num discountAmount = 0}) {
  final gross = <int>[], units = <int>[], lineDiscount = <int>[], net = <int>[];
  for (final l in lines) {
    final qpb = (l.qtyPerBox ?? 0) > 0 ? l.qtyPerBox! : null;
    if (l.looseQty != 0 && qpb == null) throw ArgumentError('loose pieces need a box size');
    final u = qpb != null ? l.quantity * qpb + l.looseQty : l.quantity;
    final g = qpb != null ? (toPaise(l.price) * u / qpb).round() : toPaise(l.price) * l.quantity;
    final wanted = l.discountPct != 0 ? _pct(g, l.discountPct) : toPaise(l.discountAmount);
    final d = wanted.clamp(0, g);
    units.add(u);
    gross.add(g);
    lineDiscount.add(d);
    net.add(g - d);
  }

  final netSum = net.fold<int>(0, (a, b) => a + b);
  final wantedOrder = discountPct != 0 ? _pct(netSum, discountPct) : toPaise(discountAmount);
  final orderDiscount = wantedOrder < netSum ? wantedOrder : netSum;
  final shares = spread(orderDiscount < 0 ? 0 : orderDiscount, net);

  final out = <PricedLine>[];
  for (var i = 0; i < lines.length; i++) {
    final x = net[i] - shares[i];
    final rate = gst && lines[i].taxRate != null ? lines[i].taxRate! : 0;
    var taxable = x;
    var tax = 0;
    if (rate != 0) {
      if (lines[i].inclusive) {
        taxable = (x * 100 / (100 + rate)).round();
        tax = x - taxable;
      } else {
        tax = _pct(x, rate);
      }
    }
    out.add(PricedLine(units[i], gross[i], lineDiscount[i], shares[i], taxable, tax, taxable + tax));
  }

  int sum(int Function(PricedLine) f) => out.fold<int>(0, (a, l) => a + f(l));
  return PricedOrder(
    out,
    sum((l) => l.gross),
    sum((l) => l.lineDiscount) + sum((l) => l.orderDiscount),
    sum((l) => l.taxable),
    sum((l) => l.tax),
    sum((l) => l.total),
  );
}

/// A unit's price for a shop, in rupees (null when the unit has no price):
/// the price list's fixed price, else the unit price adjusted by the list's %,
/// else the unit price. Rounded to the paisa. Mirrors listPrice in money.js.
double? listPrice(num? unitPrice, num? adjustPct, num? fixedPrice) {
  if (fixedPrice != null) return fixedPrice.toDouble();
  if (unitPrice == null) return null;
  return toRupees((toPaise(unitPrice) * (100 + (adjustPct ?? 0)) / 100).round());
}

/// Signed round-off to the nearest rupee, half up; 0 when off. (Invoices, Phase 2.)
int roundOff(int totalPaise, bool enabled) => enabled ? (totalPaise / 100).round() * 100 - totalPaise : 0;

/// Pieces in a quantity: boxes × box size + loose, or the plain count.
int unitsOf(int quantity, int loose, int? qtyPerBox) =>
    qtyPerBox != null && qtyPerBox > 0 ? quantity * qtyPerBox + loose : quantity;

/// Phone only, no server twin (a van sale): what stays held for the next
/// visit when [give] + [giveLoose] of a line asked as [ask] + [askLoose] is
/// handed over now, in boxes + pieces. Null when more is given than asked.
({int quantity, int loose})? heldOf(int ask, int askLoose, int give, int giveLoose, int? qtyPerBox) {
  final held = unitsOf(ask, askLoose, qtyPerBox) - unitsOf(give, giveLoose, qtyPerBox);
  if (held < 0) return null;
  if (qtyPerBox == null || qtyPerBox <= 0) return (quantity: held, loose: 0);
  return (quantity: held ~/ qtyPerBox, loose: held % qtyPerBox);
}

/// Pieces as "12 box + 3 pcs" (or "15 pcs" without a box size); negative
/// stock keeps its sign.
String piecesLabel(num pieces, int? qtyPerBox) {
  final n = pieces.round();
  if (qtyPerBox == null || qtyPerBox <= 0 || n.abs() < qtyPerBox) return '$n pcs';
  final sign = n < 0 ? '-' : '';
  final boxes = n.abs() ~/ qtyPerBox, loose = n.abs() % qtyPerBox;
  return loose == 0 ? '$sign$boxes box' : '$sign$boxes box + $loose pcs';
}

/// A return's share of an invoice line in paise (taxable, tax): proportional
/// to the units returned, and the last return takes what is left, so returns
/// add back to the line exactly. Mirrors returnedShare in services/creditNotes.js.
(int, int) returnedShare({
  required int lineUnits,
  required int lineTaxable,
  required int lineTax,
  required int returnedUnits,
  required int returnedTaxable,
  required int returnedTax,
  required int units,
}) {
  if (returnedUnits + units == lineUnits) return (lineTaxable - returnedTaxable, lineTax - returnedTax);
  return ((lineTaxable * units / lineUnits).round(), (lineTax * units / lineUnits).round());
}

/// Interstate (IGST) when both states are known and differ. Mirrors lib/gst.js.
bool isInterState(String? companyState, String? shopState) =>
    companyState != null && shopState != null && companyState != shopState;

/// One row of a GST split: [tax] paise at [rate], under a [key] (an HSN code).
class TaxRow {
  final String key;
  final num? rate;
  final int tax;
  int cgst = 0, sgst = 0, igst = 0;
  TaxRow(this.key, this.rate, this.tax);
}

/// Splits each row's tax into CGST/SGST halves (or IGST). Halves are taken
/// per rate, the odd paisa to CGST, so the rows add up to the invoice's
/// figures exactly. Mirrors splitTax in lib/gst.js, row by row.
List<TaxRow> splitTax(List<TaxRow> rows, bool interstate) {
  final upToHere = <num?, int>{};
  int ceilHalf(int x) => (x + 1) ~/ 2;
  for (final r in rows) {
    if (interstate) {
      r.igst = r.tax;
      continue;
    }
    final before = upToHere[r.rate] ?? 0;
    final after = before + r.tax;
    upToHere[r.rate] = after;
    r.cgst = ceilHalf(after) - ceilHalf(before);
    r.sgst = r.tax - r.cgst;
  }
  return rows;
}
