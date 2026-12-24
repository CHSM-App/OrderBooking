import 'package:json_annotation/json_annotation.dart';

part 'product.g.dart';

@JsonSerializable(explicitToJson: true)
class Product {
  // ===== SERVER FIELDS =====

  @JsonKey(name: 'quantity_per_box')
  final int? quantityPerBox;

  @JsonKey(name: 'product_id')
  final int? productId;

  @JsonKey(name: 'product_name')
  final String? productName;

  @JsonKey(name: 'product_type')
  final String? productType;

  @JsonKey(name: 'created_by')
  final int? createdBy;

  @JsonKey(name: 'company_id')
  final String? companyId;

  /// Pack sizes ("250 g", "1 kg"), each with its own price (FEATURE_PLAN Phase 1).
  /// Saving sends them: one with a subItemId is updated, one without is added.
  @JsonKey(name: 'subtypes', defaultValue: <ProductSubType>[])
  final List<ProductSubType> subtypes;

  /// Tax is per product; all its units share it. Used only when GST is on.
  @JsonKey(name: 'hsn_code')
  final String? hsnCode;

  @JsonKey(name: 'tax_rate')
  final double? taxRate;

  /// The unit prices already contain the GST.
  @JsonKey(name: 'price_inclusive_tax', defaultValue: false)
  final bool priceInclusiveTax;

  // ===== OPTIONAL SERVER FIELDS =====
  @JsonKey(name: 'employee_id')
  final int? employeeId;

  @JsonKey(name: 'admin_id')
  final int? adminId;

  @JsonKey(name: 'total_price')
  final double? totalPrice;


  @JsonKey(name: 'item_total_price')
  final double? itemTotalPrice;

  @JsonKey(name: 'product_unit', includeToJson: false)
  final String? productUnit;
  @JsonKey(name: 'shop_id', includeToJson: false)
  final int? shopId;
  
  @JsonKey(name: 'order_date', includeToJson: false)
  final DateTime? orderDate;

  @JsonKey(name: 'total_sales', includeToJson: false)
  final double totalSales;
  @JsonKey(name: 'order_dates', includeToJson: false)
  final List<DateTime> orderDates;

  // ===== LOCAL DB ONLY =====
  @JsonKey(ignore: true)
  final String? localId; // local UUID

  @JsonKey(ignore: true)
  final bool isSynced;

  @JsonKey(ignore: true)
  final DateTime? updatedAt;

  Product({
    this.orderDate,
    this.quantityPerBox,
    this.itemTotalPrice,
    this.productId,
    this.productName,
    this.productType,
    this.createdBy,
    this.companyId,
    this.employeeId,
    this.adminId,
    this.totalPrice,
    this.productUnit,
    this.shopId,
    this.localId,
    this.isSynced = false,
    this.updatedAt,
    this.totalSales = 0,
    this.orderDates = const [],
    this.subtypes = const [],
    this.hsnCode,
    this.taxRate,
    this.priceInclusiveTax = false,
  });

  factory Product.fromJson(Map<String, dynamic> json) =>
      _$ProductFromJson(json);

  Map<String, dynamic> toJson() => _$ProductToJson(this);

  Product copyWith({
    int? productId,
    String? productName,
    String? productType,
    int? createdBy,
    String? companyId,
    List<ProductSubType>? subtypes,
    int? employeeId,
    int? adminId,
    double? totalPrice,
    String? productUnit,
    int? shopId,
    String? localId,
    bool? isSynced,
    DateTime? updatedAt,
    DateTime? orderDate,
    double? itemTotalPrice
  }) {
    return Product(
      itemTotalPrice : itemTotalPrice ?? this.itemTotalPrice,
      orderDate: orderDate ?? this.orderDate,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productType: productType ?? this.productType,
      createdBy: createdBy ?? this.createdBy,
      companyId: companyId ?? this.companyId,
      employeeId: employeeId ?? this.employeeId,
      adminId: adminId ?? this.adminId,
      totalPrice: totalPrice ?? this.totalPrice,
      productUnit: productUnit ?? this.productUnit,
      shopId: shopId ?? this.shopId,
      localId: localId ?? this.localId,
      isSynced: isSynced ?? this.isSynced,
      updatedAt: updatedAt ?? this.updatedAt,
      quantityPerBox: quantityPerBox,
      subtypes: subtypes ?? this.subtypes,
      hsnCode: hsnCode,
      taxRate: taxRate,
      priceInclusiveTax: priceInclusiveTax,
    );
  }
}

@JsonSerializable()
class  ProductSubType {
  // ===== SERVER FIELDS =====
  @JsonKey(name: 'sub_item_id')
  final int? subItemId;

  @JsonKey(name: 'measuring_unit')
  final String? measuringUnit;

  @JsonKey(name: 'available_unit')
  final double? availableUnit;

  @JsonKey(name: 'price')
  final double? price;

  @JsonKey(name: 'quantity_per_box')
  final int? quantityPerBox;

  @JsonKey(name: 'mrp')
  final double? mrp;

  @JsonKey(name: 'barcode')
  final String? barcode;

  /// Stock in pieces; null = not tracked (FEATURE_PLAN Phase 5). Read-only here.
  @JsonKey(name: 'stock_qty', includeToJson: false)
  final double? stockQty;

  /// Pieces; at or under it the unit shows as low (Phase 5). Sent with the unit.
  @JsonKey(name: 'low_stock_threshold')
  final double? lowStockThreshold;

  /// "250 g", "1 kg", "12 pcs".
  String get label {
    final size = availableUnit == null
        ? ''
        : (availableUnit! % 1 == 0 ? availableUnit!.toInt().toString() : availableUnit.toString());
    return '$size ${measuringUnit ?? ''}'.trim();
  }

  // ===== LOCAL / UI ONLY =====
  @JsonKey(ignore: true)
  final int? total;

  @JsonKey(ignore: true)
  final String? localId; // local UUID

  @JsonKey(ignore: true)
  final String? productLocalId; // links to Product.localId for offline sync

  @JsonKey(ignore: true)
  final bool isSynced;

  ProductSubType({
    this.subItemId,
    this.measuringUnit,
    this.availableUnit,
    this.price,
    this.quantityPerBox,
    this.mrp,
    this.barcode,
    this.stockQty,
    this.lowStockThreshold,
    this.total,
    this.localId,
    this.productLocalId,
    this.isSynced = false,
  });

  factory ProductSubType.fromJson(Map<String, dynamic> json) =>
      _$ProductSubTypeFromJson(json);

  Map<String, dynamic> toJson() => _$ProductSubTypeToJson(this);

  ProductSubType copyWith({
    int? subItemId,
    String? measuringUnit,
    double? availableUnit,
    double? price,
    int? quantityPerBox,
    int? total,
    String? localId,
    String? productLocalId,
    bool? isSynced,
  }) {
    return ProductSubType(
      subItemId: subItemId ?? this.subItemId,
      measuringUnit: measuringUnit ?? this.measuringUnit,
      availableUnit: availableUnit ?? this.availableUnit,
      price: price ?? this.price,
      quantityPerBox: quantityPerBox ?? this.quantityPerBox,
      total: total ?? this.total,
      localId: localId ?? this.localId,
      productLocalId: productLocalId ?? this.productLocalId,
      isSynced: isSynced ?? this.isSynced,
      mrp: mrp,
      barcode: barcode,
      stockQty: stockQty,
      lowStockThreshold: lowStockThreshold,
    );
  }
}
