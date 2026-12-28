import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/services/print/thermal_pdf.dart';
import 'package:order_booking_app/services/print/thermal_printer.dart';

/// [w]×[h] RGBA, every pixel [px].
Uint8List image(int w, int h, List<int> px) => Uint8List.fromList([for (var i = 0; i < w * h; i++) ...px]);

const black = [0, 0, 0, 255], white = [255, 255, 255, 255], clear = [0, 0, 0, 0];
const tail = [0x0A, 0x0A, 0x0A, 0x0A, 0x1B, 0x4A, ThermalPrinter.tailFeedDots, 0x1D, 0x56, 0x41, 0x10];

// A van sale (Invoice.fromPriced) whose last line is free, one by a scheme.
Invoice bill(int count, {required bool gst}) {
  final lines = [
    for (var i = 0; i < count; i++)
      MoneyLine(price: i == count - 1 ? 0 : 120 + i, quantity: 1 + i % 3, looseQty: i % 2, qtyPerBox: 12, taxRate: gst ? [5, 12, 18][i % 3] : null),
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
    interstate: false,
    roundOffEnabled: true,
    items: [
      for (var i = 0; i < count; i++)
        InvoiceItem(
          productName: 'Item $i with a fairly long product name',
          quantity: lines[i].quantity,
          looseQty: lines[i].looseQty,
          qtyPerBox: 12,
          price: lines[i].price.toDouble(),
          taxRate: lines[i].taxRate?.toDouble(),
          hsnCode: gst ? '1905' : null,
          schemeName: i == count - 1 ? 'Buy 10 get 1' : null,
          taxableAmount: toRupees(priced.lines[i].taxable),
          taxAmount: toRupees(priced.lines[i].tax),
          totalPrice: toRupees(priced.lines[i].total),
        ),
    ],
    payments: const [Receipt(receiptId: 0, receiptNo: 'R1', receiptDate: '2026-12-24', shopId: 1, total: 100, tenders: [ReceiptTender(mode: 'cash', amount: 100)])],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('escPos', () {
    test('GS v 0 header, then a feed and a cut; never ESC @', () {
      final out = ThermalPrinter.escPos(image(576, 10, black), 576, 10, dots: 576);
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 72, 0, 10, 0]);
      expect(out.length, 8 + 72 * 10 + tail.length);
      expect(out.sublist(8, 8 + 720).every((b) => b == 0xFF), isTrue);
      expect(out.sublist(out.length - tail.length), tail);
      for (var i = 0; i + 1 < out.length; i++) {
        expect(out[i] == 0x1B && out[i + 1] == 0x40, isFalse, reason: 'ESC @ at $i');
      }
    });

    test('300 rows go as bands of 256 and 44', () {
      final out = ThermalPrinter.escPos(image(384, 300, black), 384, 300, dots: 384);
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 0x00, 0x01]);
      final second = 8 + 48 * 256;
      expect(out.sublist(second, second + 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 44, 0]);
      expect(out.length, 16 + 48 * 300 + tail.length);
    });

    test('pads a narrow image with white and clips a wide one to the dots', () {
      final padded = ThermalPrinter.escPos(image(300, 1, black), 300, 1, dots: 384);
      final row = padded.sublist(8, 8 + 48);
      expect(row.sublist(0, 37).every((b) => b == 0xFF), isTrue); // 296 dots
      expect(row[37], 0xF0); // dots 296-299
      expect(row.sublist(38).every((b) => b == 0), isTrue);

      final clipped = ThermalPrinter.escPos(image(400, 2, black), 400, 2, dots: 384);
      expect(clipped.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 2, 0]);
      expect(clipped.sublist(8, 8 + 96).every((b) => b == 0xFF), isTrue);
      expect(clipped.length, 8 + 96 + tail.length);
    });

    test('transparent and white pixels print nothing', () {
      for (final px in [clear, white]) {
        final out = ThermalPrinter.escPos(image(384, 3, px), 384, 3, dots: 384);
        expect(out.sublist(8, 8 + 144).every((b) => b == 0), isTrue);
      }
    });
  });

  test('a roll is the head width at 203 dpi, with no fixed height', () {
    expect((ThermalPdf.roll(58).width * 203 / 72).round(), 384);
    expect((ThermalPdf.roll(80).width * 203 / 72).round(), 576);
    expect(ThermalPdf.isRoll(ThermalPdf.roll(58)), isTrue);
    expect(const ThermalPrinterConfig(link: PrinterLink.lan, name: 'P', address: 'h:9100', paperMm: 58).dots, 384);
  });

  test('the printer config round-trips', () {
    const c = ThermalPrinterConfig(link: PrinterLink.usb, name: 'POS-80', address: '1155:22304', paperMm: 58);
    final back = ThermalPrinterConfig.fromJson(c.toJson());
    expect([back.link, back.name, back.address, back.paperMm], [c.link, c.name, c.address, c.paperMm]);
    expect(ThermalPrinter.parseHostPort('192.168.1.50'), ('192.168.1.50', 9100));
    expect(ThermalPrinter.parseHostPort('192.168.1.50:6001'), ('192.168.1.50', 6001));
  });

  const co = CompanySettings(
    companyName: 'Acme Distributors',
    address: 'Main road, Vengurla',
    phone: '9876543210',
    gstinNo: '27AAPFU0939F1ZV',
    fssaiNo: '11223344556677',
    stateCode: '27',
    gstEnabled: true,
    upiId: 'acme@upi',
    printSettings: PrintSettings(showUpiQr: true, termsText: 'Goods once sold will not be taken back.'),
  );

  for (final mm in [58, 80]) {
    for (final gst in [true, false]) {
      test('invoice builds on $mm mm, 45 lines, gst $gst, with a free line', () async {
        final inv = bill(45, gst: gst);
        expect(inv.items.last.isFree, isTrue);
        final pdf = await ThermalPdf.invoice(inv, co, ThermalPdf.roll(mm));
        expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      });
    }

    test('receipt builds on $mm mm, with and without the settlement', () async {
      for (final r in [
        const Receipt(
          receiptId: 1,
          receiptNo: 'R12/26/0001',
          receiptDate: '2026-12-24',
          shopId: 1,
          shopName: 'Shop',
          empName: 'Ravi',
          total: 1500,
          tenders: [ReceiptTender(mode: 'cash', amount: 1000), ReceiptTender(mode: 'upi', amount: 500, reference: 'UTR123')],
          previousBalance: 2500,
          balanceAfter: 1000,
          settled: [
            SettledBill(no: 'INV/26/0001', date: '2026-12-01', bill: 1200, paid: 1200, due: 0),
            SettledBill(no: 'INV/26/0002', date: '2026-12-10', bill: 1300, paid: 300, due: 1000),
          ],
        ),
        const Receipt(receiptId: 0, receiptNo: 'R2', receiptDate: '2026-12-24', shopId: 1, total: 50, previousBalance: 0, balanceAfter: -50),
        const Receipt(receiptId: 0, receiptNo: 'R3', receiptDate: '2026-12-24', shopId: 1, total: 50),
      ]) {
        final pdf = await ThermalPdf.receipt(r, co, ThermalPdf.roll(mm));
        expect(String.fromCharCodes(pdf.take(4)), '%PDF');
      }
      expect(String.fromCharCodes((await ThermalPdf.testPage(ThermalPdf.roll(mm))).take(4)), '%PDF');
    });
  }
}
