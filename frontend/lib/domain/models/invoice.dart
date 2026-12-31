import 'package:json_annotation/json_annotation.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/money.dart' as money show roundOff;
import 'package:order_booking_app/domain/models/ledger.dart';

part 'invoice.g.dart';

/// An invoice (GET api/invoices, api/invoices/:id). The list returns the
/// summary fields; one invoice also carries [items], [charges] and the buyer
/// and print details. Amounts are the server's (backend/src/lib/money.js).
@JsonSerializable(explicitToJson: true)
class Invoice {
  @JsonKey(name: 'invoice_id')
  final int invoiceId;
  @JsonKey(name: 'invoice_no')
  final String invoiceNo;
  @JsonKey(name: 'invoice_date')
  final String invoiceDate;
  @JsonKey(name: 'shop_id')
  final int shopId;
  @JsonKey(name: 'shop_name')
  final String? shopName;
  @JsonKey(name: 'order_id')
  final int? orderId;
  @JsonKey(name: 'employee_id')
  final int? employeeId;
  @JsonKey(name: 'emp_name')
  final String? empName;
  @JsonKey(name: 'supply_type')
  final String supplyType;
  @JsonKey(name: 'is_interstate', defaultValue: false)
  final bool isInterstate;
  @JsonKey(name: 'gst_applied', defaultValue: false)
  final bool gstApplied;
  final double? subtotal;
  @JsonKey(name: 'discount_amount')
  final double? discountAmount;
  @JsonKey(name: 'taxable_amount')
  final double taxableAmount;
  final double cgst;
  final double sgst;
  final double igst;
  @JsonKey(name: 'charges_amount')
  final double? chargesAmount;
  @JsonKey(name: 'round_off')
  final double? roundOff;
  final double total;
  /// What the device printed, when it differs from [total] (van sale).
  @JsonKey(name: 'client_total')
  final double? clientTotal;
  final String status;
  @JsonKey(name: 'cancel_reason')
  final String? cancelReason;
  @JsonKey(name: 'printed_at')
  final String? printedAt;
  @JsonKey(name: 'receipt_token')
  final String? receiptToken;
  @JsonKey(name: 'place_of_supply')
  final String? placeOfSupply;
  @JsonKey(name: 'buyer_name')
  final String? buyerName;
  @JsonKey(name: 'buyer_gstin')
  final String? buyerGstin;
  @JsonKey(name: 'buyer_address')
  final String? buyerAddress;
  @JsonKey(name: 'buyer_mobile')
  final String? buyerMobile;
  /// The shop's WhatsApp number, when it has its own (GET api/invoices/:id).
  @JsonKey(name: 'buyer_whatsapp', includeToJson: false)
  final String? buyerWhatsapp;
  @JsonKey(defaultValue: <InvoiceItem>[])
  final List<InvoiceItem> items;
  @JsonKey(defaultValue: <InvoiceCharge>[])
  final List<InvoiceCharge> charges;
  /// Its order's client id, which a payment for this invoice names.
  @JsonKey(name: 'client_order_id')
  final String? clientOrderId;
  /// Payments taken for its order (one invoice only).
  @JsonKey(defaultValue: <Receipt>[])
  final List<Receipt> payments;

  const Invoice({
    required this.invoiceId,
    required this.invoiceNo,
    required this.invoiceDate,
    required this.shopId,
    this.shopName,
    this.orderId,
    this.employeeId,
    this.empName,
    required this.supplyType,
    this.isInterstate = false,
    this.gstApplied = false,
    this.subtotal,
    this.discountAmount,
    required this.taxableAmount,
    required this.cgst,
    required this.sgst,
    required this.igst,
    this.chargesAmount,
    this.roundOff,
    required this.total,
    this.clientTotal,
    required this.status,
    this.cancelReason,
    this.printedAt,
    this.receiptToken,
    this.placeOfSupply,
    this.buyerName,
    this.buyerGstin,
    this.buyerAddress,
    this.buyerMobile,
    this.buyerWhatsapp,
    this.items = const [],
    this.charges = const [],
    this.clientOrderId,
    this.payments = const [],
  });

  /// A van sale printed on the phone before the server has it. [items] carry
  /// the line figures of [priced] (same order); the header is totalled as the
  /// server will (services/invoices.js insertInvoice): GST split per rate,
  /// then round-off.
  factory Invoice.fromPriced({
    required String invoiceNo,
    required String invoiceDate,
    required int shopId,
    String? shopName,
    String? buyerGstin,
    String? buyerAddress,
    String? buyerMobile,
    String? empName,
    required PricedOrder priced,
    required List<InvoiceItem> items,
    required bool gst,
    required bool interstate,
    required bool roundOffEnabled,
    List<Receipt> payments = const [],
  }) {
    final split = splitTax([
      for (var i = 0; i < items.length; i++) TaxRow('', items[i].taxRate, priced.lines[i].tax),
    ], interstate);
    int sum(int Function(TaxRow) f) => split.fold(0, (a, r) => a + f(r));
    final ro = money.roundOff(priced.total, roundOffEnabled); // the field shadows it here
    return Invoice(
      invoiceId: 0,
      invoiceNo: invoiceNo,
      invoiceDate: invoiceDate,
      shopId: shopId,
      shopName: shopName,
      empName: empName,
      supplyType: (buyerGstin ?? '').isEmpty ? 'B2C' : 'B2B',
      isInterstate: interstate,
      gstApplied: gst,
      subtotal: toRupees(priced.subtotal),
      discountAmount: toRupees(priced.discount),
      taxableAmount: toRupees(priced.taxable),
      cgst: toRupees(sum((r) => r.cgst)),
      sgst: toRupees(sum((r) => r.sgst)),
      igst: toRupees(sum((r) => r.igst)),
      roundOff: toRupees(ro),
      total: toRupees(priced.total + ro),
      status: 'active',
      buyerName: shopName,
      buyerGstin: buyerGstin,
      buyerAddress: buyerAddress,
      buyerMobile: buyerMobile,
      items: items,
      payments: payments,
    );
  }

  bool get isCancelled => status == 'cancelled';
  double get tax => cgst + sgst + igst;
  double get paid => payments.fold(0, (s, p) => s + p.total);
  /// What is still owed on it (to the paisa).
  double get due {
    final d = ((total - paid) * 100).round() / 100;
    return d > 0 ? d : 0;
  }
  /// "Tax Invoice" when GST applied, else "Invoice".
  String get title => gstApplied ? 'Tax Invoice' : 'Invoice';

  factory Invoice.fromJson(Map<String, dynamic> json) => _$InvoiceFromJson(json);
  Map<String, dynamic> toJson() => _$InvoiceToJson(this);
}

@JsonSerializable()
class InvoiceItem {
  @JsonKey(name: 'invoice_item_id')
  final int? invoiceItemId;
  @JsonKey(name: 'product_name')
  final String? productName;
  @JsonKey(name: 'measuring_unit')
  final String? measuringUnit;
  @JsonKey(name: 'available_unit')
  final double? availableUnit;
  final double? mrp;
  final int quantity;
  @JsonKey(name: 'loose_qty', defaultValue: 0)
  final int looseQty;
  @JsonKey(name: 'qty_per_box')
  final int? qtyPerBox;
  final double price;
  /// The unit's catalogue / price-list price: what a free line would have cost.
  @JsonKey(name: 'list_price')
  final double? listPrice;
  @JsonKey(name: 'discount_amount', defaultValue: 0)
  final double discountAmount;
  @JsonKey(name: 'tax_rate')
  final double? taxRate;
  @JsonKey(name: 'hsn_code')
  final String? hsnCode;
  @JsonKey(name: 'taxable_amount')
  final double taxableAmount;
  @JsonKey(name: 'tax_amount')
  final double taxAmount;
  @JsonKey(name: 'total_price')
  final double totalPrice;
  /// The line's trade scheme, when it has one.
  @JsonKey(name: 'scheme_name')
  final String? schemeName;

  const InvoiceItem({
    this.invoiceItemId,
    this.productName,
    this.measuringUnit,
    this.availableUnit,
    this.mrp,
    required this.quantity,
    this.looseQty = 0,
    this.qtyPerBox,
    required this.price,
    this.listPrice,
    this.discountAmount = 0,
    this.taxRate,
    this.hsnCode,
    required this.taxableAmount,
    required this.taxAmount,
    required this.totalPrice,
    this.schemeName,
  });

  /// A free line (a scheme's or given by hand) is price 0.
  bool get isFree => price == 0;
  /// What a bill prints for a free line.
  String get freeLabel => schemeName != null ? 'Offer: $schemeName' : 'Free';
  /// The rate a bill prints: a free line shows what it would have cost (null: unknown).
  double? get rate => isFree ? listPrice : price;

  /// "2 box + 3 pcs", "2 box", or "2" without a box size.
  String get quantityLabel {
    if (qtyPerBox == null || qtyPerBox == 0) return '$quantity';
    if (looseQty == 0) return '$quantity box';
    if (quantity == 0) return '$looseQty pcs';
    return '$quantity box + $looseQty pcs';
  }

  String get unitLabel {
    if (availableUnit == null) return '';
    final size = availableUnit! % 1 == 0 ? availableUnit!.toInt().toString() : availableUnit.toString();
    return '$size ${measuringUnit ?? ''}'.trim();
  }

  factory InvoiceItem.fromJson(Map<String, dynamic> json) => _$InvoiceItemFromJson(json);
  Map<String, dynamic> toJson() => _$InvoiceItemToJson(this);
}

@JsonSerializable()
class InvoiceCharge {
  final String name;
  final double amount;
  @JsonKey(name: 'tax_rate')
  final double? taxRate;
  @JsonKey(defaultValue: 0)
  final double tax;

  const InvoiceCharge({required this.name, required this.amount, this.taxRate, this.tax = 0});

  factory InvoiceCharge.fromJson(Map<String, dynamic> json) => _$InvoiceChargeFromJson(json);
  Map<String, dynamic> toJson() => _$InvoiceChargeToJson(this);
}
