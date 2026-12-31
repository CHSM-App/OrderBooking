import 'package:json_annotation/json_annotation.dart';

part 'stock.g.dart';

/// Stock and purchases (FEATURE_PLAN Phase 5). Quantities are pieces.

/// "Product · 500 ml": the size tells a product's variants apart.
String _unitLabel(String? productName, double? availableUnit, String? measuringUnit) {
  final size = availableUnit == null ? '' : (availableUnit % 1 == 0 ? '${availableUnit.toInt()}' : '$availableUnit');
  return '${productName ?? ''}${size.isEmpty ? '' : ' · $size ${measuringUnit ?? ''}'}'.trim();
}

@JsonSerializable()
class StockUnit {
  @JsonKey(name: 'sub_item_id')
  final int subItemId;
  @JsonKey(name: 'product_name')
  final String? productName;
  @JsonKey(name: 'measuring_unit')
  final String? measuringUnit;
  @JsonKey(name: 'available_unit')
  final double? availableUnit;
  @JsonKey(name: 'qty_per_box')
  final int? qtyPerBox;
  /// Null: not tracked yet (set its opening stock).
  @JsonKey(name: 'stock_qty')
  final double? stockQty;
  @JsonKey(name: 'low_stock_threshold')
  final double? lowStockThreshold;
  final String? barcode;
  @JsonKey(name: 'avg_cost')
  final double? avgCost;
  final double? value;
  @JsonKey(name: 'next_expiry')
  final String? nextExpiry;
  /// Pieces on the vans (migration 039); the godown has [stockQty] less this.
  @JsonKey(name: 'van_qty', defaultValue: 0)
  final double vanQty;

  const StockUnit({
    required this.subItemId,
    this.productName,
    this.measuringUnit,
    this.availableUnit,
    this.qtyPerBox,
    this.stockQty,
    this.lowStockThreshold,
    this.barcode,
    this.avgCost,
    this.value,
    this.nextExpiry,
    this.vanQty = 0,
  });

  String get label => _unitLabel(productName, availableUnit, measuringUnit);

  bool get isTracked => stockQty != null;
  bool get isLow => stockQty != null && stockQty! <= (lowStockThreshold ?? 0);

  factory StockUnit.fromJson(Map<String, dynamic> json) => _$StockUnitFromJson(json);
  Map<String, dynamic> toJson() => _$StockUnitToJson(this);
}

@JsonSerializable(explicitToJson: true)
class StockSummary {
  @JsonKey(defaultValue: <StockUnit>[])
  final List<StockUnit> units;
  final double value;
  const StockSummary({this.units = const [], required this.value});

  factory StockSummary.fromJson(Map<String, dynamic> json) => _$StockSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$StockSummaryToJson(this);
}

/// One unit's line in the day book.
@JsonSerializable()
class StockBookUnit {
  @JsonKey(name: 'sub_item_id')
  final int subItemId;
  @JsonKey(name: 'product_name')
  final String? productName;
  @JsonKey(name: 'measuring_unit')
  final String? measuringUnit;
  @JsonKey(name: 'available_unit')
  final double? availableUnit;
  @JsonKey(name: 'qty_per_box')
  final int? qtyPerBox;
  final double opening;
  @JsonKey(name: 'qty_in')
  final double qtyIn;
  @JsonKey(name: 'qty_out')
  final double qtyOut;
  final double closing;

  const StockBookUnit({
    required this.subItemId,
    this.productName,
    this.measuringUnit,
    this.availableUnit,
    this.qtyPerBox,
    required this.opening,
    required this.qtyIn,
    required this.qtyOut,
    required this.closing,
  });

  String get label => _unitLabel(productName, availableUnit, measuringUnit);

  factory StockBookUnit.fromJson(Map<String, dynamic> json) => _$StockBookUnitFromJson(json);
  Map<String, dynamic> toJson() => _$StockBookUnitToJson(this);
}

@JsonSerializable()
class StockMovement {
  @JsonKey(name: 'movement_id')
  final int movementId;
  @JsonKey(name: 'movement_date')
  final String movementDate;
  /// opening | purchase | sale | cancel | return | adjust | damage
  final String type;
  final double qty;
  @JsonKey(name: 'ref_type')
  final String? refType;
  @JsonKey(name: 'ref_id')
  final int? refId;
  final String? note;
  @JsonKey(name: 'batch_no')
  final String? batchNo;

  const StockMovement({
    required this.movementId,
    required this.movementDate,
    required this.type,
    required this.qty,
    this.refType,
    this.refId,
    this.note,
    this.batchNo,
  });

  factory StockMovement.fromJson(Map<String, dynamic> json) => _$StockMovementFromJson(json);
  Map<String, dynamic> toJson() => _$StockMovementToJson(this);
}

@JsonSerializable(explicitToJson: true)
class StockBook {
  final String from;
  final String to;
  @JsonKey(defaultValue: <StockBookUnit>[])
  final List<StockBookUnit> units;
  /// One unit's rows, when asked for.
  final List<StockMovement>? rows;

  const StockBook({required this.from, required this.to, this.units = const [], this.rows});

  factory StockBook.fromJson(Map<String, dynamic> json) => _$StockBookFromJson(json);
  Map<String, dynamic> toJson() => _$StockBookToJson(this);
}

@JsonSerializable()
class StockBatch {
  @JsonKey(name: 'batch_id')
  final int batchId;
  @JsonKey(name: 'sub_item_id')
  final int subItemId;
  @JsonKey(name: 'product_name')
  final String? productName;
  @JsonKey(name: 'qty_per_box')
  final int? qtyPerBox;
  @JsonKey(name: 'batch_no')
  final String batchNo;
  @JsonKey(name: 'mfg_date')
  final String? mfgDate;
  @JsonKey(name: 'expiry_date')
  final String? expiryDate;
  @JsonKey(name: 'unit_cost')
  final double? unitCost;
  @JsonKey(name: 'qty_remaining')
  final double qtyRemaining;

  const StockBatch({
    required this.batchId,
    required this.subItemId,
    this.productName,
    this.qtyPerBox,
    required this.batchNo,
    this.mfgDate,
    this.expiryDate,
    this.unitCost,
    required this.qtyRemaining,
  });

  factory StockBatch.fromJson(Map<String, dynamic> json) => _$StockBatchFromJson(json);
  Map<String, dynamic> toJson() => _$StockBatchToJson(this);
}

/// A supplier's bill (the list row; GET api/purchases/:id adds items).
@JsonSerializable()
class Purchase {
  @JsonKey(name: 'purchase_id')
  final int purchaseId;
  @JsonKey(name: 'supplier_name')
  final String supplierName;
  @JsonKey(name: 'supplier_gstin')
  final String? supplierGstin;
  @JsonKey(name: 'bill_no')
  final String billNo;
  @JsonKey(name: 'bill_date')
  final String billDate;
  @JsonKey(name: 'taxable_amount')
  final double taxableAmount;
  final double cgst;
  final double sgst;
  final double igst;
  final double total;
  @JsonKey(name: 'itc_eligible', defaultValue: true)
  final bool itcEligible;
  @JsonKey(name: 'payment_status', defaultValue: 'unpaid')
  final String paymentStatus;
  @JsonKey(name: 'amount_paid', defaultValue: 0)
  final double amountPaid;
  @JsonKey(name: 'discount_amount')
  final double? discountAmount;
  @JsonKey(name: 'round_off')
  final double? roundOff;
  final String? notes;
  @JsonKey(defaultValue: <Map<String, dynamic>>[])
  final List<Map<String, dynamic>> items;

  const Purchase({
    required this.purchaseId,
    required this.supplierName,
    this.supplierGstin,
    required this.billNo,
    required this.billDate,
    required this.taxableAmount,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.total,
    this.itcEligible = true,
    this.paymentStatus = 'unpaid',
    this.amountPaid = 0,
    this.discountAmount,
    this.roundOff,
    this.notes,
    this.items = const [],
  });

  factory Purchase.fromJson(Map<String, dynamic> json) => _$PurchaseFromJson(json);
  Map<String, dynamic> toJson() => _$PurchaseToJson(this);
}
