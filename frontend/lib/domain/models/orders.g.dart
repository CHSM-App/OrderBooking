// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'orders.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Order _$OrderFromJson(Map<String, dynamic> json) => Order(
  notes: json['notes'] as String?,
  discountPct: (json['discount_pct'] as num?)?.toDouble() ?? 0,
  discountAmount: (json['discount_amount'] as num?)?.toDouble() ?? 0,
  priceListId: (json['price_list_id'] as num?)?.toInt(),
  deliveryDate: json['delivery_date'] as String?,
  subtotal: (json['subtotal'] as num?)?.toDouble(),
  discountTotal: (json['discount_total'] as num?)?.toDouble(),
  taxAmount: (json['tax_amount'] as num?)?.toDouble(),
  cancelReason: json['cancel_reason'] as String?,
  invoiceId: (json['invoice_id'] as num?)?.toInt(),
  invoiceTotal: (json['invoice_total'] as num?)?.toDouble(),
  source: json['source'] as String?,
  approvalReason: json['approval_reason'] as String?,
  paidAmount: (json['paid_amount'] as num?)?.toDouble(),
  deliveredOn: json['delivered_on'] as String?,
  type: (json['type'] as num?)?.toInt(),
  isDelivered: (json['is_delivered'] as num?)?.toInt(),
  mobileNo: json['mobile_no'] as String?,
  regionName: json['region_name'] as String?,
  shopNamep: json['shop_name'] as String?,
  serverOrderId: (json['order_id'] as num?)?.toInt(),
  localOrderId: json['localOrderId'] as String?,
  employeeId: (json['employee_id'] as num).toInt(),
  shopId: (json['shop_id'] as num).toInt(),
  orderDate: json['order_date'] as String,
  items: (json['items'] as List<dynamic>)
      .map((e) => OrderItem.fromJson(e as Map<String, dynamic>))
      .toList(),
  address: json['address'] as String?,
  empName: json['emp_name'] as String?,
  companyId: json['company_id'] as String?,
  ownerName: json['owner_name'] as String?,
  totalPrice: (json['total_price'] as num?)?.toDouble(),
  status: json['status'] as String?,
);

Map<String, dynamic> _$OrderToJson(Order instance) => <String, dynamic>{
  'localOrderId': instance.localOrderId,
  'order_id': instance.serverOrderId,
  'employee_id': instance.employeeId,
  'shop_name': instance.shopNamep,
  'shop_id': instance.shopId,
  'emp_name': instance.empName,
  'order_date': instance.orderDate,
  'total_price': instance.totalPrice,
  'company_id': instance.companyId,
  'address': instance.address,
  'items': instance.items.map((e) => e.toJson()).toList(),
  'owner_name': instance.ownerName,
  'region_name': instance.regionName,
  'is_delivered': instance.isDelivered,
  'mobile_no': instance.mobileNo,
  'delivered_on': instance.deliveredOn,
  'type': instance.type,
  'notes': instance.notes,
  'discount_pct': instance.discountPct,
  'discount_amount': instance.discountAmount,
  'price_list_id': instance.priceListId,
  'delivery_date': instance.deliveryDate,
  'source': instance.source,
};
