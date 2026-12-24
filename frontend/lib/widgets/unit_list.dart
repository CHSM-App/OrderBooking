import 'package:flutter/material.dart';
import 'package:order_booking_app/domain/models/product.dart';

/// A product's units as compact rows: "250 g   ₹125.00   12 / box   MRP ₹15".
/// Used by the admin and employee catalogues.
class UnitList extends StatelessWidget {
  final List<ProductSubType> units;
  const UnitList({super.key, required this.units});

  static String _money(double v) => '₹${v.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    if (units.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('No units. The price is typed on each order.', style: TextStyle(fontSize: 12, color: Color(0xFF6B6B6B))),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Column(
        children: [
          for (final u in units)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(u.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                if ((u.quantityPerBox ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text('${u.quantityPerBox} / box', style: const TextStyle(fontSize: 12, color: Color(0xFF6B6B6B))),
                  ),
                if (u.mrp != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text('MRP ${_money(u.mrp!)}', style: const TextStyle(fontSize: 12, color: Color(0xFF6B6B6B))),
                  ),
                Text(u.price == null ? '—' : _money(u.price!),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFE8720C))),
              ]),
            ),
        ],
      ),
    );
  }
}
