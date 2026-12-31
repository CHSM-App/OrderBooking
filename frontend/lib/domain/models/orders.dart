import 'package:json_annotation/json_annotation.dart';
import 'order_item.dart';

part 'orders.g.dart';

@JsonSerializable(explicitToJson: true)
class Order {

  final String? localOrderId;

  @JsonKey(name: 'order_id')
  final int? serverOrderId;

  @JsonKey(name: 'employee_id')
  final int employeeId;

  @JsonKey(name : 'shop_name')
  final String? shopNamep;
  
  @JsonKey(name: 'shop_id')
  final int shopId;

  @JsonKey(name : 'emp_name')
  final String? empName;

  @JsonKey(name: 'order_date')
  final String orderDate;

  @JsonKey(name: 'total_price')
  final double totalPrice;

   @JsonKey(name: 'company_id')
  final String? companyId;

  @JsonKey(name: 'address')
  final String? address;

  @JsonKey(name: 'items')
  final List<OrderItem> items;

  @JsonKey(name: 'owner_name')
  final String? ownerName;

  @JsonKey(name: 'region_name')
  final String? regionName;

  @JsonKey(name: 'is_delivered')
  final int? isDelivered;

  @JsonKey(name: 'mobile_no')
  final String? mobileNo;

  /// From the server, derived: pending_approval, booked, invoiced, delivered
  /// or cancelled. Null for an order still waiting to sync.
  @JsonKey(includeToJson: false)
  final String? status;

  @JsonKey(name: 'delivered_on')
  final String? deliveredOn;

  final int? type;

  final String? notes;

  /// The order-level discount entered: a % or ₹ (not both). Sent to the server.
  @JsonKey(name: 'discount_pct', defaultValue: 0)
  final double discountPct;

  @JsonKey(name: 'discount_amount', defaultValue: 0)
  final double discountAmount;

  /// The price list it is priced on. Sent: null = the shop's, 0 = unit
  /// prices. From the server: the list used, null = unit prices.
  @JsonKey(name: 'price_list_id')
  final int? priceListId;

  /// A future order's delivery day, 'YYYY-MM-DD'; null = none. Sent, and
  /// changed later by the admin or the SO (POST api/orders/:id/delivery-date).
  @JsonKey(name: 'delivery_date')
  final String? deliveryDate;

  /// This phone only: the local id of a shop added offline, while [shopId]
  /// is 0 (the queue sets [shopId] once the shop syncs).
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? shopLocalId;

  // ── From the server only ──────────────────────────────────────────────────
  /// Before discounts and tax.
  @JsonKey(includeToJson: false)
  final double? subtotal;

  /// All discounts, line and order.
  @JsonKey(name: 'discount_total', includeToJson: false)
  final double? discountTotal;

  @JsonKey(name: 'tax_amount', includeToJson: false)
  final double? taxAmount;

  @JsonKey(name: 'cancel_reason', includeToJson: false)
  final String? cancelReason;

  @JsonKey(name: 'invoice_id', includeToJson: false)
  final int? invoiceId;

  /// Its invoice's total (rounded off; less for short supply), once invoiced.
  @JsonKey(name: 'invoice_total', includeToJson: false)
  final double? invoiceTotal;

  /// Paid with the order or at delivery (receipts naming it); the rest is
  /// on the shop's account as credit.
  @JsonKey(name: 'paid_amount', includeToJson: false)
  final double? paidAmount;

  /// field (the app), phone (taken over a call, no visit), portal (the
  /// shop's link) or quotation (Phase 8). Sent: phone or null (field).
  final String? source;

  /// Why it waits for approval, then the admin's note (Phase 9).
  @JsonKey(name: 'approval_reason', includeToJson: false)
  final String? approvalReason;

  bool get isCancelled => status == 'cancelled';

  /// What the shop owes for it: the invoice's total once invoiced (it is
  /// rounded off, the order is not), else the order's.
  double get payable => invoiceTotal ?? totalPrice;

  Order({
    this.notes,
    this.discountPct = 0,
    this.discountAmount = 0,
    this.priceListId,
    this.deliveryDate,
    this.shopLocalId,
    this.subtotal,
    this.discountTotal,
    this.taxAmount,
    this.cancelReason,
    this.invoiceId,
    this.invoiceTotal,
    this.source,
    this.approvalReason,
    this.paidAmount,
    this.deliveredOn,
    this.type,
    this.isDelivered,
    this.mobileNo,
    this.regionName,
    this.shopNamep,
    this.serverOrderId,
    this.localOrderId,
    required this.employeeId,
    required this.shopId,
    required this.orderDate,
    required this.items,
    this.address,
    this.empName,
    this.companyId,
    this.ownerName,
    double? totalPrice,
    this.status,
  }) : totalPrice =
          totalPrice ?? items.fold(0, (sum, i) => sum + i.totalPrice);

  factory Order.fromJson(Map<String, dynamic> json) {
    final normalized = Map<String, dynamic>.from(json);
    normalized['order_id'] ??= json['orderId'];
    normalized['employee_id'] ??= json['employeeId'];
    normalized['shop_id'] ??= json['shopId'];
    normalized['shop_name'] ??= json['shopName'];
    normalized['emp_name'] ??=
        json['employee_name'] ?? json['employeeName'] ?? json['empName'];
    normalized['address'] ??= json['shop_address'] ?? json['shopAddress'];
    normalized['order_date'] ??= json['orderDate'];
    normalized['total_price'] ??= json['totalPrice'];
    normalized['company_id'] ??= json['companyId'];
    normalized['owner_name'] ??= json['ownerName'];
    normalized['region_name'] ??= json['regionName'];
    normalized['mobile_no'] ??= json['mobileNo'];
    normalized['is_delivered'] ??= json['isDelivered'];
    normalized['delivered_on'] ??= json['deliveredOn'];
    normalized['type'] ??= json['type'];

    final items = normalized['items'];
    if (items is List) {
      normalized['items'] = items.map((e) {
        if (e is Map<String, dynamic>) {
          final item = Map<String, dynamic>.from(e);
          final unit = item['product_unit'];
          if (unit == null) item['product_unit'] = '';
          return item;
        }
        return e;
      }).toList();
    }

    return _$OrderFromJson(normalized);
  }

  Map<String, dynamic> toJson() => _$OrderToJson(this);
}
