// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'invoice.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Invoice _$InvoiceFromJson(Map<String, dynamic> json) => Invoice(
  invoiceId: (json['invoice_id'] as num).toInt(),
  invoiceNo: json['invoice_no'] as String,
  invoiceDate: json['invoice_date'] as String,
  shopId: (json['shop_id'] as num).toInt(),
  shopName: json['shop_name'] as String?,
  orderId: (json['order_id'] as num?)?.toInt(),
  employeeId: (json['employee_id'] as num?)?.toInt(),
  empName: json['emp_name'] as String?,
  supplyType: json['supply_type'] as String,
  isInterstate: json['is_interstate'] as bool? ?? false,
  gstApplied: json['gst_applied'] as bool? ?? false,
  subtotal: (json['subtotal'] as num?)?.toDouble(),
  discountAmount: (json['discount_amount'] as num?)?.toDouble(),
  taxableAmount: (json['taxable_amount'] as num).toDouble(),
  cgst: (json['cgst'] as num).toDouble(),
  sgst: (json['sgst'] as num).toDouble(),
  igst: (json['igst'] as num).toDouble(),
  chargesAmount: (json['charges_amount'] as num?)?.toDouble(),
  roundOff: (json['round_off'] as num?)?.toDouble(),
  total: (json['total'] as num).toDouble(),
  clientTotal: (json['client_total'] as num?)?.toDouble(),
  status: json['status'] as String,
  cancelReason: json['cancel_reason'] as String?,
  printedAt: json['printed_at'] as String?,
  receiptToken: json['receipt_token'] as String?,
  placeOfSupply: json['place_of_supply'] as String?,
  buyerName: json['buyer_name'] as String?,
  buyerGstin: json['buyer_gstin'] as String?,
  buyerAddress: json['buyer_address'] as String?,
  buyerMobile: json['buyer_mobile'] as String?,
  buyerWhatsapp: json['buyer_whatsapp'] as String?,
  items:
      (json['items'] as List<dynamic>?)
          ?.map((e) => InvoiceItem.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  charges:
      (json['charges'] as List<dynamic>?)
          ?.map((e) => InvoiceCharge.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  clientOrderId: json['client_order_id'] as String?,
  payments:
      (json['payments'] as List<dynamic>?)
          ?.map((e) => Receipt.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

Map<String, dynamic> _$InvoiceToJson(Invoice instance) => <String, dynamic>{
  'invoice_id': instance.invoiceId,
  'invoice_no': instance.invoiceNo,
  'invoice_date': instance.invoiceDate,
  'shop_id': instance.shopId,
  'shop_name': instance.shopName,
  'order_id': instance.orderId,
  'employee_id': instance.employeeId,
  'emp_name': instance.empName,
  'supply_type': instance.supplyType,
  'is_interstate': instance.isInterstate,
  'gst_applied': instance.gstApplied,
  'subtotal': instance.subtotal,
  'discount_amount': instance.discountAmount,
  'taxable_amount': instance.taxableAmount,
  'cgst': instance.cgst,
  'sgst': instance.sgst,
  'igst': instance.igst,
  'charges_amount': instance.chargesAmount,
  'round_off': instance.roundOff,
  'total': instance.total,
  'client_total': instance.clientTotal,
  'status': instance.status,
  'cancel_reason': instance.cancelReason,
  'printed_at': instance.printedAt,
  'receipt_token': instance.receiptToken,
  'place_of_supply': instance.placeOfSupply,
  'buyer_name': instance.buyerName,
  'buyer_gstin': instance.buyerGstin,
  'buyer_address': instance.buyerAddress,
  'buyer_mobile': instance.buyerMobile,
  'items': instance.items.map((e) => e.toJson()).toList(),
  'charges': instance.charges.map((e) => e.toJson()).toList(),
  'client_order_id': instance.clientOrderId,
  'payments': instance.payments.map((e) => e.toJson()).toList(),
};

InvoiceItem _$InvoiceItemFromJson(Map<String, dynamic> json) => InvoiceItem(
  invoiceItemId: (json['invoice_item_id'] as num?)?.toInt(),
  productName: json['product_name'] as String?,
  measuringUnit: json['measuring_unit'] as String?,
  availableUnit: (json['available_unit'] as num?)?.toDouble(),
  mrp: (json['mrp'] as num?)?.toDouble(),
  quantity: (json['quantity'] as num).toInt(),
  looseQty: (json['loose_qty'] as num?)?.toInt() ?? 0,
  qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
  price: (json['price'] as num).toDouble(),
  listPrice: (json['list_price'] as num?)?.toDouble(),
  discountAmount: (json['discount_amount'] as num?)?.toDouble() ?? 0,
  taxRate: (json['tax_rate'] as num?)?.toDouble(),
  hsnCode: json['hsn_code'] as String?,
  taxableAmount: (json['taxable_amount'] as num).toDouble(),
  taxAmount: (json['tax_amount'] as num).toDouble(),
  totalPrice: (json['total_price'] as num).toDouble(),
  schemeName: json['scheme_name'] as String?,
);

Map<String, dynamic> _$InvoiceItemToJson(InvoiceItem instance) =>
    <String, dynamic>{
      'invoice_item_id': instance.invoiceItemId,
      'product_name': instance.productName,
      'measuring_unit': instance.measuringUnit,
      'available_unit': instance.availableUnit,
      'mrp': instance.mrp,
      'quantity': instance.quantity,
      'loose_qty': instance.looseQty,
      'qty_per_box': instance.qtyPerBox,
      'price': instance.price,
      'list_price': instance.listPrice,
      'discount_amount': instance.discountAmount,
      'tax_rate': instance.taxRate,
      'hsn_code': instance.hsnCode,
      'taxable_amount': instance.taxableAmount,
      'tax_amount': instance.taxAmount,
      'total_price': instance.totalPrice,
      'scheme_name': instance.schemeName,
    };

InvoiceCharge _$InvoiceChargeFromJson(Map<String, dynamic> json) =>
    InvoiceCharge(
      name: json['name'] as String,
      amount: (json['amount'] as num).toDouble(),
      taxRate: (json['tax_rate'] as num?)?.toDouble(),
      tax: (json['tax'] as num?)?.toDouble() ?? 0,
    );

Map<String, dynamic> _$InvoiceChargeToJson(InvoiceCharge instance) =>
    <String, dynamic>{
      'name': instance.name,
      'amount': instance.amount,
      'tax_rate': instance.taxRate,
      'tax': instance.tax,
    };
