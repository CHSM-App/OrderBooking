// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'order_item.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

OrderItem _$OrderItemFromJson(Map<String, dynamic> json) => OrderItem(
  productName: json['product_name'] as String?,
  measuringUnit: json['measuring_unit'] as String?,
  productId: (json['product_id'] as num).toInt(),
  subItemId: (json['sub_item_id'] as num?)?.toInt(),
  productUnit: json['product_unit'] as String,
  price: (json['price'] as num).toDouble(),
  quantity: (json['quantity'] as num).toInt(),
  looseQty: (json['loose_qty'] as num?)?.toInt() ?? 0,
  discountPct: (json['discount_pct'] as num?)?.toDouble() ?? 0,
  discountAmount: (json['discount_amount'] as num?)?.toDouble() ?? 0,
  orderItemId: (json['order_item_id'] as num?)?.toInt(),
  qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
  discountTotal: (json['discount_total'] as num?)?.toDouble(),
  taxRate: (json['tax_rate'] as num?)?.toDouble(),
  taxAmount: (json['tax_amount'] as num?)?.toDouble(),
  hsnCode: json['hsn_code'] as String?,
  listPrice: (json['list_price'] as num?)?.toDouble(),
  schemeId: (json['scheme_id'] as num?)?.toInt(),
  totalPrice: (json['total_price'] as num?)?.toDouble(),
);

Map<String, dynamic> _$OrderItemToJson(OrderItem instance) => <String, dynamic>{
  'product_id': instance.productId,
  'product_name': instance.productName,
  'sub_item_id': instance.subItemId,
  'product_unit': instance.productUnit,
  'price': instance.price,
  'quantity': instance.quantity,
  'loose_qty': instance.looseQty,
  'discount_pct': instance.discountPct,
  'discount_amount': instance.discountAmount,
  'total_price': instance.totalPrice,
  'measuring_unit': instance.measuringUnit,
};
