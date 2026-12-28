import 'package:json_annotation/json_annotation.dart';
import 'package:order_booking_app/core/money.dart' show toPaise, toRupees;
import 'package:order_booking_app/core/settle.dart';

part 'ledger.g.dart';

/// Shop accounts (FEATURE_PLAN Phase 4): receipts, credit notes, a shop's
/// statement and the admin's outstanding list. Amounts are the server's.

@JsonSerializable()
class ReceiptTender {
  /// cash | upi | cheque | bank | other
  final String mode;
  final double amount;
  final String? reference;
  @JsonKey(name: 'cheque_date')
  final String? chequeDate;

  const ReceiptTender({required this.mode, required this.amount, this.reference, this.chequeDate});

  factory ReceiptTender.fromJson(Map<String, dynamic> json) => _$ReceiptTenderFromJson(json);
  Map<String, dynamic> toJson() => _$ReceiptTenderToJson(this);
}

/// A bill a receipt settled (rupees): its amount, what this payment paid and
/// what is left. [date] is null for an undated opening balance.
@JsonSerializable()
class SettledBill {
  final String no;
  final String? date;
  final double bill;
  final double paid;
  final double due;

  const SettledBill({required this.no, this.date, required this.bill, required this.paid, required this.due});

  factory SettledBill.fromJson(Map<String, dynamic> json) => _$SettledBillFromJson(json);
  Map<String, dynamic> toJson() => _$SettledBillToJson(this);
}

const tenderModes = {'cash': 'Cash', 'upi': 'UPI', 'card': 'Card', 'cheque': 'Cheque', 'bank': 'Bank transfer', 'other': 'Other'};

@JsonSerializable(explicitToJson: true)
class Receipt {
  @JsonKey(name: 'receipt_id')
  final int receiptId;
  @JsonKey(name: 'receipt_no')
  final String receiptNo;
  @JsonKey(name: 'receipt_date')
  final String receiptDate;
  @JsonKey(name: 'shop_id')
  final int shopId;
  @JsonKey(name: 'shop_name')
  final String? shopName;
  /// The shop's numbers, for sending it to WhatsApp (not sent back).
  @JsonKey(name: 'shop_mobile', includeToJson: false)
  final String? shopMobile;
  @JsonKey(name: 'shop_whatsapp', includeToJson: false)
  final String? shopWhatsapp;
  @JsonKey(name: 'emp_name')
  final String? empName;
  final double total;
  final String? notes;
  @JsonKey(defaultValue: 'active')
  final String status;
  @JsonKey(name: 'cancel_reason')
  final String? cancelReason;
  @JsonKey(name: 'receipt_token')
  final String? receiptToken;
  @JsonKey(defaultValue: <ReceiptTender>[])
  final List<ReceiptTender> tenders;
  /// What the shop owed before and after this payment (negative: an
  /// advance), and the bills it settled. From GET api/receipts/:id, or
  /// [withSettlement]; null when neither had the account.
  @JsonKey(name: 'previous_balance')
  final double? previousBalance;
  @JsonKey(name: 'balance_after')
  final double? balanceAfter;
  @JsonKey(defaultValue: <SettledBill>[])
  final List<SettledBill> settled;

  const Receipt({
    required this.receiptId,
    required this.receiptNo,
    required this.receiptDate,
    required this.shopId,
    this.shopName,
    this.shopMobile,
    this.shopWhatsapp,
    this.empName,
    required this.total,
    this.notes,
    this.status = 'active',
    this.cancelReason,
    this.receiptToken,
    this.tenders = const [],
    this.previousBalance,
    this.balanceAfter,
    this.settled = const [],
  });

  bool get isCancelled => status == 'cancelled';
  /// Its methods, e.g. "Cash + UPI".
  String get modes => tenders.map((t) => tenderModes[t.mode] ?? t.mode).join(' + ');

  /// This receipt with its settlement worked out from [s], the shop's
  /// statement loaded before the payment (a field receipt is queued offline,
  /// so the server can't give it). Entries as the server builds them
  /// (services/ledger.js): the opening balance first, then the rows.
  Receipt withSettlement(ShopStatement s) {
    final opening = toPaise(s.opening);
    final r = settle([
      if (opening != 0)
        SettleEntry(
          no: 'Opening balance',
          date: s.shop['opening_balance_date'] as String?,
          debit: opening > 0 ? opening : 0,
          credit: opening < 0 ? -opening : 0,
        ),
      for (final e in s.rows) SettleEntry(no: e.no, date: e.date, debit: toPaise(e.debit), credit: toPaise(e.credit)),
    ], toPaise(total));
    return Receipt(
      receiptId: receiptId,
      receiptNo: receiptNo,
      receiptDate: receiptDate,
      shopId: shopId,
      shopName: shopName,
      shopMobile: shopMobile,
      shopWhatsapp: shopWhatsapp,
      empName: empName,
      total: total,
      notes: notes,
      status: status,
      cancelReason: cancelReason,
      receiptToken: receiptToken,
      tenders: tenders,
      previousBalance: toRupees(r.previous),
      balanceAfter: toRupees(r.after),
      settled: [
        for (final b in r.rows)
          SettledBill(no: b.no, date: b.date, bill: toRupees(b.bill), paid: toRupees(b.paid), due: toRupees(b.due)),
      ],
    );
  }

  factory Receipt.fromJson(Map<String, dynamic> json) => _$ReceiptFromJson(json);
  Map<String, dynamic> toJson() => _$ReceiptToJson(this);
}

@JsonSerializable()
class CreditNoteItem {
  @JsonKey(name: 'invoice_item_id')
  final int invoiceItemId;
  @JsonKey(name: 'product_name')
  final String? productName;
  @JsonKey(name: 'qty_per_box')
  final int? qtyPerBox;
  @JsonKey(name: 'tax_rate')
  final double? taxRate;
  @JsonKey(name: 'hsn_code')
  final String? hsnCode;
  final int quantity;
  @JsonKey(name: 'loose_qty', defaultValue: 0)
  final int looseQty;
  @JsonKey(name: 'taxable_amount')
  final double taxableAmount;
  @JsonKey(name: 'tax_amount')
  final double taxAmount;
  @JsonKey(name: 'total_price')
  final double totalPrice;
  @JsonKey(defaultValue: false)
  final bool restock;

  const CreditNoteItem({
    required this.invoiceItemId,
    this.productName,
    this.qtyPerBox,
    this.taxRate,
    this.hsnCode,
    required this.quantity,
    this.looseQty = 0,
    required this.taxableAmount,
    required this.taxAmount,
    required this.totalPrice,
    this.restock = false,
  });

  String get quantityLabel {
    if (qtyPerBox == null || qtyPerBox == 0) return '$quantity';
    if (looseQty == 0) return '$quantity box';
    if (quantity == 0) return '$looseQty pcs';
    return '$quantity box + $looseQty pcs';
  }

  factory CreditNoteItem.fromJson(Map<String, dynamic> json) => _$CreditNoteItemFromJson(json);
  Map<String, dynamic> toJson() => _$CreditNoteItemToJson(this);
}

const returnReasons = {
  'damaged': 'Damaged',
  'expired': 'Expired',
  'unsold': 'Unsold',
  'rate_diff': 'Rate difference',
  'other': 'Other',
};

@JsonSerializable(explicitToJson: true)
class CreditNote {
  @JsonKey(name: 'cn_id')
  final int cnId;
  @JsonKey(name: 'cn_no')
  final String cnNo;
  @JsonKey(name: 'cn_date')
  final String cnDate;
  @JsonKey(name: 'invoice_id')
  final int invoiceId;
  @JsonKey(name: 'invoice_no')
  final String? invoiceNo;
  @JsonKey(name: 'invoice_date')
  final String? invoiceDate;
  @JsonKey(name: 'gst_applied', defaultValue: false)
  final bool gstApplied;
  @JsonKey(name: 'is_interstate', defaultValue: false)
  final bool isInterstate;
  @JsonKey(name: 'shop_id')
  final int shopId;
  @JsonKey(name: 'shop_name')
  final String? shopName;
  @JsonKey(name: 'buyer_address')
  final String? buyerAddress;
  @JsonKey(name: 'buyer_gstin')
  final String? buyerGstin;
  final String reason;
  @JsonKey(name: 'settle_mode')
  final String settleMode;
  @JsonKey(name: 'refund_mode')
  final String? refundMode;
  @JsonKey(name: 'taxable_amount')
  final double taxableAmount;
  final double cgst;
  final double sgst;
  final double igst;
  final double total;
  final String? notes;
  @JsonKey(defaultValue: 'active')
  final String status;
  @JsonKey(name: 'cancel_reason')
  final String? cancelReason;
  @JsonKey(name: 'receipt_token')
  final String? receiptToken;
  @JsonKey(defaultValue: <CreditNoteItem>[])
  final List<CreditNoteItem> items;

  const CreditNote({
    required this.cnId,
    required this.cnNo,
    required this.cnDate,
    required this.invoiceId,
    this.invoiceNo,
    this.invoiceDate,
    this.gstApplied = false,
    this.isInterstate = false,
    required this.shopId,
    this.shopName,
    this.buyerAddress,
    this.buyerGstin,
    required this.reason,
    required this.settleMode,
    this.refundMode,
    required this.taxableAmount,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.total,
    this.notes,
    this.status = 'active',
    this.cancelReason,
    this.receiptToken,
    this.items = const [],
  });

  bool get isCancelled => status == 'cancelled';

  factory CreditNote.fromJson(Map<String, dynamic> json) => _$CreditNoteFromJson(json);
  Map<String, dynamic> toJson() => _$CreditNoteToJson(this);
}

@JsonSerializable()
class StatementRow {
  /// invoice | receipt | credit_note
  final String kind;
  final int id;
  final String no;
  final String date;
  final double debit;
  final double credit;
  final double balance;

  const StatementRow({
    required this.kind,
    required this.id,
    required this.no,
    required this.date,
    required this.debit,
    required this.credit,
    required this.balance,
  });

  factory StatementRow.fromJson(Map<String, dynamic> json) => _$StatementRowFromJson(json);
  Map<String, dynamic> toJson() => _$StatementRowToJson(this);
}

/// GET api/shops/:id/ledger. [balance] is today's; negative = an advance.
@JsonSerializable(explicitToJson: true)
class ShopStatement {
  final Map<String, dynamic> shop;
  final String? from;
  final String? to;
  final double opening;
  @JsonKey(defaultValue: <StatementRow>[])
  final List<StatementRow> rows;
  final double closing;
  final double balance;

  const ShopStatement({
    required this.shop,
    this.from,
    this.to,
    required this.opening,
    this.rows = const [],
    required this.closing,
    required this.balance,
  });

  String get shopName => shop['shop_name'] as String? ?? '';
  double? get creditLimit => (shop['credit_limit'] as num?)?.toDouble();

  factory ShopStatement.fromJson(Map<String, dynamic> json) => _$ShopStatementFromJson(json);
  Map<String, dynamic> toJson() => _$ShopStatementToJson(this);
}

/// GET api/outstanding: a shop with a balance; [buckets] are 0-30, 31-60,
/// 61-90 and 90+ days (credits pay the oldest invoices first).
@JsonSerializable()
class OutstandingShop {
  @JsonKey(name: 'shop_id')
  final int shopId;
  @JsonKey(name: 'shop_name')
  final String? shopName;
  @JsonKey(name: 'mobile_no')
  final String? mobileNo;
  @JsonKey(name: 'region_name')
  final String? regionName;
  @JsonKey(name: 'credit_limit')
  final double? creditLimit;
  final double balance;
  @JsonKey(name: 'oldest_due')
  final String? oldestDue;
  @JsonKey(defaultValue: <double>[])
  final List<double> buckets;

  const OutstandingShop({
    required this.shopId,
    this.shopName,
    this.mobileNo,
    this.regionName,
    this.creditLimit,
    required this.balance,
    this.oldestDue,
    this.buckets = const [],
  });

  factory OutstandingShop.fromJson(Map<String, dynamic> json) => _$OutstandingShopFromJson(json);
  Map<String, dynamic> toJson() => _$OutstandingShopToJson(this);
}
