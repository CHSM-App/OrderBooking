// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stock.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

StockUnit _$StockUnitFromJson(Map<String, dynamic> json) => StockUnit(
  subItemId: (json['sub_item_id'] as num).toInt(),
  productName: json['product_name'] as String?,
  measuringUnit: json['measuring_unit'] as String?,
  availableUnit: (json['available_unit'] as num?)?.toDouble(),
  qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
  stockQty: (json['stock_qty'] as num?)?.toDouble(),
  lowStockThreshold: (json['low_stock_threshold'] as num?)?.toDouble(),
  barcode: json['barcode'] as String?,
  avgCost: (json['avg_cost'] as num?)?.toDouble(),
  value: (json['value'] as num?)?.toDouble(),
  nextExpiry: json['next_expiry'] as String?,
  vanQty: (json['van_qty'] as num?)?.toDouble() ?? 0,
);

Map<String, dynamic> _$StockUnitToJson(StockUnit instance) => <String, dynamic>{
  'sub_item_id': instance.subItemId,
  'product_name': instance.productName,
  'measuring_unit': instance.measuringUnit,
  'available_unit': instance.availableUnit,
  'qty_per_box': instance.qtyPerBox,
  'stock_qty': instance.stockQty,
  'low_stock_threshold': instance.lowStockThreshold,
  'barcode': instance.barcode,
  'avg_cost': instance.avgCost,
  'value': instance.value,
  'next_expiry': instance.nextExpiry,
  'van_qty': instance.vanQty,
};

StockSummary _$StockSummaryFromJson(Map<String, dynamic> json) => StockSummary(
  units:
      (json['units'] as List<dynamic>?)
          ?.map((e) => StockUnit.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  value: (json['value'] as num).toDouble(),
);

Map<String, dynamic> _$StockSummaryToJson(StockSummary instance) =>
    <String, dynamic>{
      'units': instance.units.map((e) => e.toJson()).toList(),
      'value': instance.value,
    };

StockBookUnit _$StockBookUnitFromJson(Map<String, dynamic> json) =>
    StockBookUnit(
      subItemId: (json['sub_item_id'] as num).toInt(),
      productName: json['product_name'] as String?,
      measuringUnit: json['measuring_unit'] as String?,
      availableUnit: (json['available_unit'] as num?)?.toDouble(),
      qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
      opening: (json['opening'] as num).toDouble(),
      qtyIn: (json['qty_in'] as num).toDouble(),
      qtyOut: (json['qty_out'] as num).toDouble(),
      closing: (json['closing'] as num).toDouble(),
    );

Map<String, dynamic> _$StockBookUnitToJson(StockBookUnit instance) =>
    <String, dynamic>{
      'sub_item_id': instance.subItemId,
      'product_name': instance.productName,
      'measuring_unit': instance.measuringUnit,
      'available_unit': instance.availableUnit,
      'qty_per_box': instance.qtyPerBox,
      'opening': instance.opening,
      'qty_in': instance.qtyIn,
      'qty_out': instance.qtyOut,
      'closing': instance.closing,
    };

StockMovement _$StockMovementFromJson(Map<String, dynamic> json) =>
    StockMovement(
      movementId: (json['movement_id'] as num).toInt(),
      movementDate: json['movement_date'] as String,
      type: json['type'] as String,
      qty: (json['qty'] as num).toDouble(),
      refType: json['ref_type'] as String?,
      refId: (json['ref_id'] as num?)?.toInt(),
      note: json['note'] as String?,
      batchNo: json['batch_no'] as String?,
    );

Map<String, dynamic> _$StockMovementToJson(StockMovement instance) =>
    <String, dynamic>{
      'movement_id': instance.movementId,
      'movement_date': instance.movementDate,
      'type': instance.type,
      'qty': instance.qty,
      'ref_type': instance.refType,
      'ref_id': instance.refId,
      'note': instance.note,
      'batch_no': instance.batchNo,
    };

StockBook _$StockBookFromJson(Map<String, dynamic> json) => StockBook(
  from: json['from'] as String,
  to: json['to'] as String,
  units:
      (json['units'] as List<dynamic>?)
          ?.map((e) => StockBookUnit.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  rows: (json['rows'] as List<dynamic>?)
      ?.map((e) => StockMovement.fromJson(e as Map<String, dynamic>))
      .toList(),
);

Map<String, dynamic> _$StockBookToJson(StockBook instance) => <String, dynamic>{
  'from': instance.from,
  'to': instance.to,
  'units': instance.units.map((e) => e.toJson()).toList(),
  'rows': instance.rows?.map((e) => e.toJson()).toList(),
};

StockBatch _$StockBatchFromJson(Map<String, dynamic> json) => StockBatch(
  batchId: (json['batch_id'] as num).toInt(),
  subItemId: (json['sub_item_id'] as num).toInt(),
  productName: json['product_name'] as String?,
  qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
  batchNo: json['batch_no'] as String,
  mfgDate: json['mfg_date'] as String?,
  expiryDate: json['expiry_date'] as String?,
  unitCost: (json['unit_cost'] as num?)?.toDouble(),
  qtyRemaining: (json['qty_remaining'] as num).toDouble(),
);

Map<String, dynamic> _$StockBatchToJson(StockBatch instance) =>
    <String, dynamic>{
      'batch_id': instance.batchId,
      'sub_item_id': instance.subItemId,
      'product_name': instance.productName,
      'qty_per_box': instance.qtyPerBox,
      'batch_no': instance.batchNo,
      'mfg_date': instance.mfgDate,
      'expiry_date': instance.expiryDate,
      'unit_cost': instance.unitCost,
      'qty_remaining': instance.qtyRemaining,
    };

Purchase _$PurchaseFromJson(Map<String, dynamic> json) => Purchase(
  purchaseId: (json['purchase_id'] as num).toInt(),
  supplierName: json['supplier_name'] as String,
  supplierGstin: json['supplier_gstin'] as String?,
  billNo: json['bill_no'] as String,
  billDate: json['bill_date'] as String,
  taxableAmount: (json['taxable_amount'] as num).toDouble(),
  cgst: (json['cgst'] as num).toDouble(),
  sgst: (json['sgst'] as num).toDouble(),
  igst: (json['igst'] as num).toDouble(),
  total: (json['total'] as num).toDouble(),
  itcEligible: json['itc_eligible'] as bool? ?? true,
  paymentStatus: json['payment_status'] as String? ?? 'unpaid',
  amountPaid: (json['amount_paid'] as num?)?.toDouble() ?? 0,
  discountAmount: (json['discount_amount'] as num?)?.toDouble(),
  roundOff: (json['round_off'] as num?)?.toDouble(),
  notes: json['notes'] as String?,
  items:
      (json['items'] as List<dynamic>?)
          ?.map((e) => e as Map<String, dynamic>)
          .toList() ??
      [],
);

Map<String, dynamic> _$PurchaseToJson(Purchase instance) => <String, dynamic>{
  'purchase_id': instance.purchaseId,
  'supplier_name': instance.supplierName,
  'supplier_gstin': instance.supplierGstin,
  'bill_no': instance.billNo,
  'bill_date': instance.billDate,
  'taxable_amount': instance.taxableAmount,
  'cgst': instance.cgst,
  'sgst': instance.sgst,
  'igst': instance.igst,
  'total': instance.total,
  'itc_eligible': instance.itcEligible,
  'payment_status': instance.paymentStatus,
  'amount_paid': instance.amountPaid,
  'discount_amount': instance.discountAmount,
  'round_off': instance.roundOff,
  'notes': instance.notes,
  'items': instance.items,
};
