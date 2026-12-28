import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Trade schemes (FEATURE_PLAN Phase 9): a line-for-line mirror of
// backend/src/lib/schemes.js, so the order form shows (and a van sale prints)
// what the server will charge. test/core/schemes_test.dart runs the same
// cases as backend/test/unit/schemes.test.js: keep the two in step.

class SchemeSlab {
  final num min, pct;
  const SchemeSlab(this.min, this.pct);
}

class Scheme {
  final int schemeId;
  final String name, kind; // free | qty_pct | per_box | value_pct
  final int? productId, subItemId, buyQty, freeSubItemId, freeQty, regionId, outletType;
  final List<SchemeSlab> slabs;
  final num? amount;
  final String startsOn;
  final String? endsOn;

  const Scheme({
    required this.schemeId,
    required this.name,
    required this.kind,
    this.productId,
    this.subItemId,
    this.buyQty,
    this.freeSubItemId,
    this.freeQty,
    this.regionId,
    this.outletType,
    this.slabs = const [],
    this.amount,
    required this.startsOn,
    this.endsOn,
  });

  factory Scheme.fromJson(Map<String, dynamic> j) => Scheme(
        schemeId: j['scheme_id'] as int,
        name: '${j['name']}',
        kind: '${j['kind']}',
        productId: j['product_id'] as int?,
        subItemId: j['sub_item_id'] as int?,
        buyQty: j['buy_qty'] as int?,
        freeSubItemId: j['free_sub_item_id'] as int?,
        freeQty: j['free_qty'] as int?,
        regionId: j['region_id'] as int?,
        outletType: j['outlet_type'] as int?,
        slabs: [for (final s in (j['slabs'] as List? ?? const [])) SchemeSlab(s['min'] as num, s['pct'] as num)],
        amount: j['amount'] as num?,
        startsOn: '${j['starts_on']}'.substring(0, 10),
        endsOn: j['ends_on'] == null ? null : '${j['ends_on']}'.substring(0, 10),
      );
}

/// A free unit other than the one bought: its product and box size.
class FreeUnit {
  final int productId;
  final int? qtyPerBox;
  const FreeUnit(this.productId, this.qtyPerBox);
}

/// A line going into the engine (rupees), and what comes out of it.
class SchemeLine {
  final int productId;
  final int? subItemId;
  final int quantity, looseQty;
  final int? qtyPerBox;
  final num price, discountPct, discountAmount;
  final int? schemeId;
  final bool free;

  const SchemeLine({
    required this.productId,
    this.subItemId,
    required this.quantity,
    this.looseQty = 0,
    this.qtyPerBox,
    required this.price,
    this.discountPct = 0,
    this.discountAmount = 0,
    this.schemeId,
    this.free = false,
  });

  SchemeLine copyWith({num? discountPct, num? discountAmount, int? schemeId}) => SchemeLine(
        productId: productId,
        subItemId: subItemId,
        quantity: quantity,
        looseQty: looseQty,
        qtyPerBox: qtyPerBox,
        price: price,
        discountPct: discountPct ?? this.discountPct,
        discountAmount: discountAmount ?? this.discountAmount,
        schemeId: schemeId ?? this.schemeId,
        free: free,
      );
}

class SchemeResult {
  /// Paid lines in the order given, then the free lines.
  final List<SchemeLine> lines;
  final num orderDiscountPct, orderDiscountAmount;
  final List<Scheme> applied;
  const SchemeResult(this.lines, this.orderDiscountPct, this.orderDiscountAmount, this.applied);
}

bool _counts(Scheme s, String date, int? regionId, int? outletType) =>
    s.startsOn.compareTo(date) <= 0 &&
    (s.endsOn == null || date.compareTo(s.endsOn!) <= 0) &&
    (s.regionId == null || s.regionId == regionId) &&
    (s.outletType == null || s.outletType == outletType);

bool _forLine(Scheme s, SchemeLine l) => s.subItemId != null ? s.subItemId == l.subItemId : s.productId == l.productId;

int _units(SchemeLine l) => l.qtyPerBox != null && l.qtyPerBox! > 0 ? l.quantity * l.qtyPerBox! + l.looseQty : l.quantity;
int _gross(SchemeLine l) =>
    l.qtyPerBox != null && l.qtyPerBox! > 0 ? (toPaise(l.price) * _units(l) / l.qtyPerBox!).round() : toPaise(l.price) * l.quantity;
int _wholeBoxes(SchemeLine l) => l.qtyPerBox != null && l.qtyPerBox! > 0 ? _units(l) ~/ l.qtyPerBox! : l.quantity;

/// The % of the highest slab whose min is reached, else 0.
num slabPct(List<SchemeSlab> slabs, num value) {
  SchemeSlab? best;
  for (final s in slabs) {
    if (value >= s.min && (best == null || s.min > best.min)) best = s;
  }
  return best?.pct ?? 0;
}

({num pct, int paise}) _worth(Scheme s, SchemeLine l) {
  final gross = _gross(l);
  if (s.kind == 'qty_pct') {
    final p = slabPct(s.slabs, l.qtyPerBox != null && l.qtyPerBox! > 0 ? _units(l) / l.qtyPerBox! : l.quantity);
    return (pct: p, paise: (gross * p / 100).round());
  }
  final off = toPaise(s.amount ?? 0) * _wholeBoxes(l);
  return (pct: 0, paise: off < gross ? off : gross);
}

SchemeResult applySchemes(
  List<SchemeLine> lines,
  List<Scheme> schemes, {
  required String date,
  int? regionId,
  int? outletType,
  Map<int, FreeUnit> units = const {},
  num orderDiscountPct = 0,
  num orderDiscountAmount = 0,
}) {
  final live = schemes.where((s) => _counts(s, date, regionId, outletType)).toList()
    ..sort((a, b) => a.schemeId.compareTo(b.schemeId));
  final applied = <int, Scheme>{};

  final paid = <SchemeLine>[];
  for (final l in lines) {
    Scheme? bestS;
    ({num pct, int paise})? bestW;
    for (final s in live) {
      if ((s.kind != 'qty_pct' && s.kind != 'per_box') || !_forLine(s, l)) continue;
      final w = _worth(s, l);
      if (w.paise > 0 && (bestW == null || w.paise > bestW.paise)) {
        bestS = s;
        bestW = w;
      }
    }
    if (bestS == null) {
      paid.add(l);
      continue;
    }
    applied[bestS.schemeId] = bestS;
    paid.add(bestS.kind == 'qty_pct'
        ? l.copyWith(discountPct: bestW!.pct, discountAmount: 0, schemeId: bestS.schemeId)
        : l.copyWith(discountPct: 0, discountAmount: bestW!.paise / 100, schemeId: bestS.schemeId));
  }

  final free = <SchemeLine>[];
  for (final l in lines) {
    if (toPaise(l.price) == 0) continue; // free goods earn no more free goods
    for (final s in live) {
      if (s.kind != 'free' || s.subItemId != l.subItemId) continue;
      final sets = _wholeBoxes(l) ~/ (s.buyQty ?? 1);
      final sub = s.freeSubItemId ?? s.subItemId;
      final u = sub == l.subItemId ? FreeUnit(l.productId, l.qtyPerBox) : units[sub];
      if (sets == 0 || u == null) continue;
      free.add(SchemeLine(
        productId: u.productId,
        subItemId: sub,
        quantity: sets * (s.freeQty ?? 0),
        qtyPerBox: u.qtyPerBox,
        price: 0,
        schemeId: s.schemeId,
        free: true,
      ));
      applied[s.schemeId] = s;
      break;
    }
  }

  final gross = lines.fold<int>(0, (a, l) => a + _gross(l)) / 100;
  Scheme? bestV;
  num bestP = 0;
  for (final s in live) {
    if (s.kind != 'value_pct') continue;
    final p = slabPct(s.slabs, gross);
    if (p > 0 && (bestV == null || p > bestP)) {
      bestV = s;
      bestP = p;
    }
  }
  if (bestV != null) applied[bestV.schemeId] = bestV;
  return SchemeResult(
    [...paid, ...free],
    bestV != null ? bestP : orderDiscountPct,
    bestV != null ? 0 : orderDiscountAmount,
    applied.values.toList(),
  );
}

// ── The device copy of the live schemes ─────────────────────────────────────

class SchemeBook {
  final List<Scheme> schemes;
  final Map<int, FreeUnit> units;
  const SchemeBook(this.schemes, this.units);
  static const empty = SchemeBook([], {});

  factory SchemeBook.fromJson(Map<String, dynamic> j) => SchemeBook(
        [for (final s in (j['schemes'] as List? ?? const [])) Scheme.fromJson(Map<String, dynamic>.from(s as Map))],
        {
          for (final u in (j['units'] as List? ?? const []))
            u['sub_item_id'] as int: FreeUnit(u['product_id'] as int, u['qty_per_box'] as int?),
        },
      );
}

/// GET api/schemes/active, kept on the device so the order form works offline.
class SchemeBookNotifier extends StateNotifier<SchemeBook> {
  final Ref ref;
  SchemeBookNotifier(this.ref) : super(SchemeBook.empty);
  static const _key = 'active_schemes_v1';

  Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null && mounted) state = SchemeBook.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    try {
      final fresh = Map<String, dynamic>.from(await ref.read(apiServiceProvider).getActiveSchemes() as Map);
      if (mounted) state = SchemeBook.fromJson(fresh);
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(fresh));
    } catch (_) {}
  }
}

final schemeBookProvider = StateNotifierProvider<SchemeBookNotifier, SchemeBook>((ref) => SchemeBookNotifier(ref));

/// MoneyLine for a scheme line (tax from the caller).
MoneyLine moneyLineOf(SchemeLine l, {num? taxRate, bool inclusive = false}) => MoneyLine(
      price: l.price,
      quantity: l.quantity,
      looseQty: l.looseQty,
      qtyPerBox: l.qtyPerBox,
      discountPct: l.discountPct,
      discountAmount: l.discountAmount,
      taxRate: taxRate,
      inclusive: inclusive,
    );
