import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/amount_words.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';
import 'package:pdf/pdf.dart';

// A van sale as the order form builds it (Invoice.fromPriced).
Invoice vanSale(int lineCount, {required bool gst, required bool interstate, bool free = false}) {
  final lines = [
    for (var i = 0; i < lineCount; i++)
      MoneyLine(price: 120 + i, quantity: 1 + i % 3, looseQty: i % 2, qtyPerBox: 12, discountPct: i % 4 == 0 ? 5 : 0,
          taxRate: gst ? [5, 12, 18][i % 3] : null),
    // A scheme's free line, then one given by hand.
    if (free) for (var i = 0; i < 2; i++) MoneyLine(price: 0, quantity: 1, qtyPerBox: 12, taxRate: gst ? 5 : null),
  ];
  final priced = priceOrder(lines, gst: gst, discountAmount: 37);
  return Invoice.fromPriced(
    invoiceNo: 'V12/26/0001',
    invoiceDate: '2026-12-24',
    shopId: 1,
    shopName: 'Shop',
    buyerGstin: gst ? '27AAPFU0939F1ZV' : null,
    priced: priced,
    gst: gst,
    interstate: interstate,
    roundOffEnabled: true,
    items: [
      for (var i = 0; i < lines.length; i++)
        InvoiceItem(
          productName: 'Item $i',
          quantity: lines[i].quantity,
          looseQty: lines[i].looseQty,
          qtyPerBox: 12,
          price: lines[i].price.toDouble(),
          taxRate: lines[i].taxRate?.toDouble(),
          hsnCode: gst ? '1905' : null,
          taxableAmount: toRupees(priced.lines[i].taxable),
          taxAmount: toRupees(priced.lines[i].tax),
          totalPrice: toRupees(priced.lines[i].total),
          schemeName: i == lineCount ? 'Buy 10 get 1' : null,
        ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const co = CompanySettings(
    companyName: 'Acme',
    gstinNo: '27AAPFU0939F1ZV',
    stateCode: '27',
    gstEnabled: true,
    upiId: 'acme@upi',
    printSettings: PrintSettings(showUpiQr: true, showBank: true, showMrp: true, termsText: 'Goods once sold...'),
  );

  test('van-sale totals are the money engine\'s, split per rate', () {
    final inv = vanSale(45, gst: true, interstate: false);
    final lines = [
      for (var i = 0; i < 45; i++)
        MoneyLine(price: 120 + i, quantity: 1 + i % 3, looseQty: i % 2, qtyPerBox: 12, discountPct: i % 4 == 0 ? 5 : 0, taxRate: [5, 12, 18][i % 3]),
    ];
    final priced = priceOrder(lines, gst: true, discountAmount: 37);
    expect(inv.total, toRupees(priced.total + roundOff(priced.total, true)));
    expect(toPaise(inv.cgst + inv.sgst), priced.tax);
    expect(inv.cgst - inv.sgst, inInclusiveRange(0, 0.03), reason: 'at most a paisa per rate to CGST');
    expect(inv.supplyType, 'B2B');

    // The HSN rows add up to the header's halves.
    final rows = InvoicePdf.hsnRows(inv);
    expect(rows.fold<int>(0, (s, r) => s + r.$1.cgst), toPaise(inv.cgst));
    expect(rows.fold<int>(0, (s, r) => s + r.$1.sgst), toPaise(inv.sgst));

    final igst = vanSale(3, gst: true, interstate: true);
    expect(igst.cgst + igst.sgst, 0);
    expect(toPaise(igst.igst), InvoicePdf.hsnRows(igst).fold<int>(0, (s, r) => s + r.$1.igst));
  });

  test('splitTax rows match lib/gst.js (odd paisa to CGST per rate)', () {
    final rows = splitTax([TaxRow('a', 5, 101), TaxRow('b', 5, 101), TaxRow('c', 18, 1801)], false);
    expect([for (final r in rows) r.cgst], [51, 50, 901]);
    expect([for (final r in rows) r.sgst], [50, 51, 900]);
  });

  test('returnedShare matches services/creditNotes.js: the last return takes what is left', () {
    // 3 boxes of 12 = 36 pieces, taxable 1000.00, tax 50.00 (the backend unit test's case).
    final first = returnedShare(
        lineUnits: 36, lineTaxable: 100000, lineTax: 5000, returnedUnits: 0, returnedTaxable: 0, returnedTax: 0, units: 7);
    expect(first, ((100000 * 7 / 36).round(), (5000 * 7 / 36).round()));
    final rest = returnedShare(
        lineUnits: 36, lineTaxable: 100000, lineTax: 5000, returnedUnits: 7, returnedTaxable: first.$1, returnedTax: first.$2, units: 29);
    expect(first.$1 + rest.$1, 100000);
    expect(first.$2 + rest.$2, 5000);
    expect(unitsOf(2, 3, 12), 27);
    expect(unitsOf(5, 0, null), 5);
  });

  test('piecesLabel shows stock as boxes and pieces', () {
    expect(piecesLabel(27, 12), '2 box + 3 pcs');
    expect(piecesLabel(24, 12), '2 box');
    expect(piecesLabel(7, 12), '7 pcs');
    expect(piecesLabel(15, null), '15 pcs');
    expect(piecesLabel(-27, 12), '-2 box + 3 pcs');
    expect(piecesLabel(-6, 12), '-6 pcs');
  });

  for (final format in [PdfPageFormat.a4, PdfPageFormat.a5]) {
    test('receipt, credit note and statement build (${format.width.round()} pt wide)', () async {
      const receipt = Receipt(
        receiptId: 0,
        receiptNo: 'R12/26/0001',
        receiptDate: '2026-12-24',
        shopId: 1,
        shopName: 'Shop',
        total: 150,
        tenders: [ReceiptTender(mode: 'cash', amount: 100), ReceiptTender(mode: 'cheque', amount: 50, reference: '000123', chequeDate: '2026-12-30')],
      );
      const cn = CreditNote(
        cnId: 0,
        cnNo: 'C12/26/0001',
        cnDate: '2026-12-24',
        invoiceId: 1,
        invoiceNo: 'V12/26/0001',
        gstApplied: true,
        shopId: 1,
        reason: 'damaged',
        settleMode: 'refund',
        refundMode: 'cash',
        taxableAmount: 100,
        cgst: 2.5,
        sgst: 2.5,
        igst: 0,
        total: 105,
        items: [CreditNoteItem(invoiceItemId: 1, productName: 'Item', qtyPerBox: 12, taxRate: 5, quantity: 1, looseQty: 2, taxableAmount: 100, taxAmount: 5, totalPrice: 105)],
      );
      final statement = ShopStatement(
        shop: const {'shop_name': 'Shop', 'address': 'Main road'},
        from: '2026-04-01',
        to: '2026-12-24',
        opening: 50,
        rows: [
          for (var i = 0; i < 60; i++)
            StatementRow(kind: i.isEven ? 'invoice' : 'receipt', id: i, no: 'X/$i', date: '2026-12-01', debit: i.isEven ? 100 : 0, credit: i.isEven ? 0 : 90, balance: 50.0 + i * 5),
        ],
        closing: 350,
        balance: -20,
      );
      // Previous / Paid / After and the settled bills, as from the statement.
      final settled = receipt.withSettlement(statement);
      expect([settled.previousBalance, settled.balanceAfter, settled.settled.length], [350, 200, 2]);
      for (final pdf in [
        await InvoicePdf.receipt(receipt, co, format),
        await InvoicePdf.receipt(settled, co, format),
        await InvoicePdf.creditNote(cn, co, format),
        await InvoicePdf.statement(statement, co, format),
      ]) {
        expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      }
    });
  }

  test('amount in words', () {
    expect(amountToWords(590), 'Five Hundred Ninety Rupees only');
    expect(amountToWords(1234.5), 'One Thousand Two Hundred Thirty Four Rupees and Fifty Paise only');
  });

  for (final format in {'A4': PdfPageFormat.a4, 'A5': PdfPageFormat.a5}.entries) {
    for (final count in [1, 45]) {
      for (final (gst, inter) in [(true, false), (true, true), (false, false)]) {
        test('invoice builds: ${format.key}, $count lines, gst $gst, interstate $inter', () async {
          final pdf = await InvoicePdf.invoice(vanSale(count, gst: gst, interstate: inter), co, format.value);
          expect(String.fromCharCodes(pdf.take(4)), '%PDF');
        });
      }
    }

    for (final gst in [true, false]) {
      test('invoice with a scheme and a hand-given free line builds: ${format.key}, gst $gst', () async {
        final inv = vanSale(3, gst: gst, interstate: false, free: true);
        expect([for (final i in inv.items.skip(3)) (i.isFree, i.freeLabel, i.totalPrice)],
            [(true, 'Offer: Buy 10 get 1', 0), (true, 'Free', 0)]);
        final pdf = await InvoicePdf.invoice(inv, co, format.value);
        expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      });
    }

    test('order slips build: ${format.key}', () async {
      final order = Order(
        shopId: 1,
        employeeId: 1,
        shopNamep: 'Shop',
        orderDate: '2026-12-24T10:00:00',
        totalPrice: 590,
        items: [
          for (var i = 0; i < 45; i++)
            OrderItem(productId: i, productName: 'Item $i', productUnit: '', price: 10, quantity: 2, taxAmount: 1.8, totalPrice: 21.8),
          OrderItem(productId: 99, productName: 'Free item', productUnit: '', price: 0, quantity: 1, schemeId: 3),
        ],
      );
      final pdf = await InvoicePdf.orderSlips([order, order], [1, 2], co, format.value);
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    });
  }
}
