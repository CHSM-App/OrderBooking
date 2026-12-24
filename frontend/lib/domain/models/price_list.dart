import 'package:json_annotation/json_annotation.dart';
import 'package:order_booking_app/core/money.dart';

part 'price_list.g.dart';

/// A price list (GET api/price-lists): an optional % on every unit's price
/// plus fixed prices for chosen units. A shop uses at most one.
@JsonSerializable(explicitToJson: true)
class PriceList {
  @JsonKey(name: 'price_list_id', includeToJson: false)
  final int? priceListId;
  final String name;
  /// e.g. -5 = 5% below each unit's price; null = no adjustment.
  @JsonKey(name: 'adjust_pct')
  final double? adjustPct;
  @JsonKey(defaultValue: <PriceListItem>[])
  final List<PriceListItem> items;

  const PriceList({this.priceListId, required this.name, this.adjustPct, this.items = const []});

  /// This list's price for a unit (same rule as the server's listPrice).
  double? priceFor(int? subItemId, double? unitPrice) {
    final fixed = subItemId == null ? null : items.where((i) => i.subItemId == subItemId).firstOrNull?.price;
    return listPrice(unitPrice, adjustPct, fixed);
  }

  factory PriceList.fromJson(Map<String, dynamic> json) => _$PriceListFromJson(json);
  Map<String, dynamic> toJson() => _$PriceListToJson(this);
}

@JsonSerializable()
class PriceListItem {
  @JsonKey(name: 'sub_item_id')
  final int subItemId;
  final double price;

  const PriceListItem({required this.subItemId, required this.price});

  factory PriceListItem.fromJson(Map<String, dynamic> json) => _$PriceListItemFromJson(json);
  Map<String, dynamic> toJson() => _$PriceListItemToJson(this);
}
