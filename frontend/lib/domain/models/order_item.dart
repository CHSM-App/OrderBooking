import 'package:json_annotation/json_annotation.dart';

part 'order_item.g.dart';

@JsonSerializable()
class OrderItem {
  @JsonKey(name: 'product_id')
  final int productId;

  @JsonKey(name:'product_name')
  final String? productName;

  // Null: the product has no unit (the API rejects 0, so null is how "no
  // unit" goes to and comes from the server).
  @JsonKey(name: 'sub_item_id')
  final int? subItemId;

  @JsonKey(name: 'product_unit')
  final String productUnit;

  /// Per box when the unit has a box size (core/money.dart).
  @JsonKey(name: 'price')
  final double price;

  /// Whole boxes (or pieces, for a unit without a box size).
  @JsonKey(name: 'quantity')
  final int quantity;

  /// Pieces beyond the whole boxes.
  @JsonKey(name: 'loose_qty', defaultValue: 0)
  final int looseQty;

  /// The line's own discount: a % or ₹ (not both). Sent to the server.
  @JsonKey(name: 'discount_pct', defaultValue: 0)
  final double discountPct;

  @JsonKey(name: 'discount_amount', defaultValue: 0)
  final double discountAmount;

  /// The line total. Lines built in the app pass the money engine's figure;
  /// lines from the server carry the server's.
  @JsonKey(name: 'total_price')
  final double totalPrice;

  @JsonKey(name: 'measuring_unit')
  final String? measuringUnit;

  // ── From the server only (the order as it priced it) ──────────────────────
  /// Needed to invoice part of an order (short supply).
  @JsonKey(name: 'order_item_id', includeToJson: false)
  final int? orderItemId;

  @JsonKey(name: 'qty_per_box', includeToJson: false)
  final int? qtyPerBox;

  /// All ₹ off this line: its own discount plus its share of the order's.
  @JsonKey(name: 'discount_total', includeToJson: false)
  final double? discountTotal;

  @JsonKey(name: 'tax_rate', includeToJson: false)
  final double? taxRate;

  @JsonKey(name: 'tax_amount', includeToJson: false)
  final double? taxAmount;

  @JsonKey(name: 'hsn_code', includeToJson: false)
  final String? hsnCode;

  @JsonKey(name: 'list_price', includeToJson: false)
  final double? listPrice;

  /// The trade scheme that set this line (its free goods or its discount).
  /// A price-0 line without one was given free by hand.
  @JsonKey(name: 'scheme_id', includeToJson: false)
  final int? schemeId;

  OrderItem({
    this.productName,
    this.measuringUnit,
    required this.productId,
    this.subItemId,
    required this.productUnit,
    required this.price,
    required this.quantity,
    this.looseQty = 0,
    this.discountPct = 0,
    this.discountAmount = 0,
    this.orderItemId,
    this.qtyPerBox,
    this.discountTotal,
    this.taxRate,
    this.taxAmount,
    this.hsnCode,
    this.listPrice,
    this.schemeId,
    double? totalPrice,
  }) : totalPrice = totalPrice ?? price * quantity;

  /// A free line (a scheme's or given by hand) is price 0.
  bool get isFree => price == 0;

  /// "2 box + 3 pcs", "2 box", "5 pcs", or just "2" for a product without a box size.
  String get quantityLabel {
    if (qtyPerBox == null || qtyPerBox == 0) return '$quantity';
    if (looseQty == 0) return '$quantity box';
    if (quantity == 0) return '$looseQty pcs';
    return '$quantity box + $looseQty pcs';
  }

  factory OrderItem.fromJson(Map<String, dynamic> json) =>
      _$OrderItemFromJson(json);

  Map<String, dynamic> toJson() => _$OrderItemToJson(this);
}
