// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ledger.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ReceiptTender _$ReceiptTenderFromJson(Map<String, dynamic> json) =>
    ReceiptTender(
      mode: json['mode'] as String,
      amount: (json['amount'] as num).toDouble(),
      reference: json['reference'] as String?,
      chequeDate: json['cheque_date'] as String?,
    );

Map<String, dynamic> _$ReceiptTenderToJson(ReceiptTender instance) =>
    <String, dynamic>{
      'mode': instance.mode,
      'amount': instance.amount,
      'reference': instance.reference,
      'cheque_date': instance.chequeDate,
    };

SettledBill _$SettledBillFromJson(Map<String, dynamic> json) => SettledBill(
  no: json['no'] as String,
  date: json['date'] as String?,
  bill: (json['bill'] as num).toDouble(),
  paid: (json['paid'] as num).toDouble(),
  due: (json['due'] as num).toDouble(),
);

Map<String, dynamic> _$SettledBillToJson(SettledBill instance) =>
    <String, dynamic>{
      'no': instance.no,
      'date': instance.date,
      'bill': instance.bill,
      'paid': instance.paid,
      'due': instance.due,
    };

Receipt _$ReceiptFromJson(Map<String, dynamic> json) => Receipt(
  receiptId: (json['receipt_id'] as num).toInt(),
  receiptNo: json['receipt_no'] as String,
  receiptDate: json['receipt_date'] as String,
  shopId: (json['shop_id'] as num).toInt(),
  shopName: json['shop_name'] as String?,
  shopMobile: json['shop_mobile'] as String?,
  shopWhatsapp: json['shop_whatsapp'] as String?,
  empName: json['emp_name'] as String?,
  total: (json['total'] as num).toDouble(),
  notes: json['notes'] as String?,
  status: json['status'] as String? ?? 'active',
  cancelReason: json['cancel_reason'] as String?,
  receiptToken: json['receipt_token'] as String?,
  tenders:
      (json['tenders'] as List<dynamic>?)
          ?.map((e) => ReceiptTender.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  previousBalance: (json['previous_balance'] as num?)?.toDouble(),
  balanceAfter: (json['balance_after'] as num?)?.toDouble(),
  settled:
      (json['settled'] as List<dynamic>?)
          ?.map((e) => SettledBill.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

Map<String, dynamic> _$ReceiptToJson(Receipt instance) => <String, dynamic>{
  'receipt_id': instance.receiptId,
  'receipt_no': instance.receiptNo,
  'receipt_date': instance.receiptDate,
  'shop_id': instance.shopId,
  'shop_name': instance.shopName,
  'emp_name': instance.empName,
  'total': instance.total,
  'notes': instance.notes,
  'status': instance.status,
  'cancel_reason': instance.cancelReason,
  'receipt_token': instance.receiptToken,
  'tenders': instance.tenders.map((e) => e.toJson()).toList(),
  'previous_balance': instance.previousBalance,
  'balance_after': instance.balanceAfter,
  'settled': instance.settled.map((e) => e.toJson()).toList(),
};

CreditNoteItem _$CreditNoteItemFromJson(Map<String, dynamic> json) =>
    CreditNoteItem(
      invoiceItemId: (json['invoice_item_id'] as num).toInt(),
      productName: json['product_name'] as String?,
      qtyPerBox: (json['qty_per_box'] as num?)?.toInt(),
      taxRate: (json['tax_rate'] as num?)?.toDouble(),
      hsnCode: json['hsn_code'] as String?,
      quantity: (json['quantity'] as num).toInt(),
      looseQty: (json['loose_qty'] as num?)?.toInt() ?? 0,
      taxableAmount: (json['taxable_amount'] as num).toDouble(),
      taxAmount: (json['tax_amount'] as num).toDouble(),
      totalPrice: (json['total_price'] as num).toDouble(),
      restock: json['restock'] as bool? ?? false,
    );

Map<String, dynamic> _$CreditNoteItemToJson(CreditNoteItem instance) =>
    <String, dynamic>{
      'invoice_item_id': instance.invoiceItemId,
      'product_name': instance.productName,
      'qty_per_box': instance.qtyPerBox,
      'tax_rate': instance.taxRate,
      'hsn_code': instance.hsnCode,
      'quantity': instance.quantity,
      'loose_qty': instance.looseQty,
      'taxable_amount': instance.taxableAmount,
      'tax_amount': instance.taxAmount,
      'total_price': instance.totalPrice,
      'restock': instance.restock,
    };

CreditNote _$CreditNoteFromJson(Map<String, dynamic> json) => CreditNote(
  cnId: (json['cn_id'] as num).toInt(),
  cnNo: json['cn_no'] as String,
  cnDate: json['cn_date'] as String,
  invoiceId: (json['invoice_id'] as num).toInt(),
  invoiceNo: json['invoice_no'] as String?,
  invoiceDate: json['invoice_date'] as String?,
  gstApplied: json['gst_applied'] as bool? ?? false,
  isInterstate: json['is_interstate'] as bool? ?? false,
  shopId: (json['shop_id'] as num).toInt(),
  shopName: json['shop_name'] as String?,
  buyerAddress: json['buyer_address'] as String?,
  buyerGstin: json['buyer_gstin'] as String?,
  reason: json['reason'] as String,
  settleMode: json['settle_mode'] as String,
  refundMode: json['refund_mode'] as String?,
  taxableAmount: (json['taxable_amount'] as num).toDouble(),
  cgst: (json['cgst'] as num).toDouble(),
  sgst: (json['sgst'] as num).toDouble(),
  igst: (json['igst'] as num).toDouble(),
  total: (json['total'] as num).toDouble(),
  notes: json['notes'] as String?,
  status: json['status'] as String? ?? 'active',
  cancelReason: json['cancel_reason'] as String?,
  receiptToken: json['receipt_token'] as String?,
  items:
      (json['items'] as List<dynamic>?)
          ?.map((e) => CreditNoteItem.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

Map<String, dynamic> _$CreditNoteToJson(CreditNote instance) =>
    <String, dynamic>{
      'cn_id': instance.cnId,
      'cn_no': instance.cnNo,
      'cn_date': instance.cnDate,
      'invoice_id': instance.invoiceId,
      'invoice_no': instance.invoiceNo,
      'invoice_date': instance.invoiceDate,
      'gst_applied': instance.gstApplied,
      'is_interstate': instance.isInterstate,
      'shop_id': instance.shopId,
      'shop_name': instance.shopName,
      'buyer_address': instance.buyerAddress,
      'buyer_gstin': instance.buyerGstin,
      'reason': instance.reason,
      'settle_mode': instance.settleMode,
      'refund_mode': instance.refundMode,
      'taxable_amount': instance.taxableAmount,
      'cgst': instance.cgst,
      'sgst': instance.sgst,
      'igst': instance.igst,
      'total': instance.total,
      'notes': instance.notes,
      'status': instance.status,
      'cancel_reason': instance.cancelReason,
      'receipt_token': instance.receiptToken,
      'items': instance.items.map((e) => e.toJson()).toList(),
    };

StatementRow _$StatementRowFromJson(Map<String, dynamic> json) => StatementRow(
  kind: json['kind'] as String,
  id: (json['id'] as num).toInt(),
  no: json['no'] as String,
  date: json['date'] as String,
  debit: (json['debit'] as num).toDouble(),
  credit: (json['credit'] as num).toDouble(),
  balance: (json['balance'] as num).toDouble(),
);

Map<String, dynamic> _$StatementRowToJson(StatementRow instance) =>
    <String, dynamic>{
      'kind': instance.kind,
      'id': instance.id,
      'no': instance.no,
      'date': instance.date,
      'debit': instance.debit,
      'credit': instance.credit,
      'balance': instance.balance,
    };

ShopStatement _$ShopStatementFromJson(Map<String, dynamic> json) =>
    ShopStatement(
      shop: json['shop'] as Map<String, dynamic>,
      from: json['from'] as String?,
      to: json['to'] as String?,
      opening: (json['opening'] as num).toDouble(),
      rows:
          (json['rows'] as List<dynamic>?)
              ?.map((e) => StatementRow.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      closing: (json['closing'] as num).toDouble(),
      balance: (json['balance'] as num).toDouble(),
    );

Map<String, dynamic> _$ShopStatementToJson(ShopStatement instance) =>
    <String, dynamic>{
      'shop': instance.shop,
      'from': instance.from,
      'to': instance.to,
      'opening': instance.opening,
      'rows': instance.rows.map((e) => e.toJson()).toList(),
      'closing': instance.closing,
      'balance': instance.balance,
    };

OutstandingShop _$OutstandingShopFromJson(Map<String, dynamic> json) =>
    OutstandingShop(
      shopId: (json['shop_id'] as num).toInt(),
      shopName: json['shop_name'] as String?,
      mobileNo: json['mobile_no'] as String?,
      regionName: json['region_name'] as String?,
      creditLimit: (json['credit_limit'] as num?)?.toDouble(),
      balance: (json['balance'] as num).toDouble(),
      oldestDue: json['oldest_due'] as String?,
      buckets:
          (json['buckets'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          [],
    );

Map<String, dynamic> _$OutstandingShopToJson(OutstandingShop instance) =>
    <String, dynamic>{
      'shop_id': instance.shopId,
      'shop_name': instance.shopName,
      'mobile_no': instance.mobileNo,
      'region_name': instance.regionName,
      'credit_limit': instance.creditLimit,
      'balance': instance.balance,
      'oldest_due': instance.oldestDue,
      'buckets': instance.buckets,
    };
