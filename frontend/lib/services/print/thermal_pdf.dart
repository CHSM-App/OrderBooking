import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';

/// Bills and receipts on 58/80 mm thermal rolls (FEATURE_PLAN), laid out after
/// Billing Software's _buildReceiptRows / _buildSettlementRows. One pw.Page of
/// infinite height (MultiPage asserts a finite one, and Expanded/Spacer have
/// no height to share), rastered by ThermalPrinter.printPdf. Black only: grey
/// thresholds away. No logo: a colour logo prints as a black blob.
class ThermalPdf {
  /// The printable width of a [paperMm] roll at 203 dpi (384 or 576 dots), so
  /// the raster needs no scaling; the height grows with the content.
  static PdfPageFormat roll(int paperMm) =>
      PdfPageFormat((paperMm == 58 ? 384 : 576) * 72 / 203, double.infinity, marginAll: 4);

  static bool isRoll(PdfPageFormat f) => f.height == double.infinity;

  static String _amt(num v) => v.toStringAsFixed(2);
  static String _rate(num? r) => r == null ? '' : (r % 1 == 0 ? '${r.toInt()}' : '$r');
  /// A balance; negative is an advance ("Cr"), as on the statement.
  static String _bal(double v) => v < -0.004 ? '${InvoicePdf.money(-v)} Cr' : InvoicePdf.money(v);

  static Future<Uint8List> _doc(String title, PdfPageFormat roll, List<pw.Widget> Function(_Roll r) body) async {
    final doc = pw.Document(title: title, theme: await InvoicePdf.theme());
    doc.addPage(pw.Page(
      pageFormat: roll,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: body(_Roll(roll))),
    ));
    return doc.save();
  }

  static Future<Uint8List> testPage(PdfPageFormat roll) => _doc('Printer test', roll, (r) => [
        r.center('Printer test', size: r.title, bold: true),
        r.center('${r.narrow ? 58 : 80} mm paper'),
        r.rule(),
        // Both edges should print; a cut-off box means the wrong paper size.
        pw.Container(height: 24, decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.5))),
        r.rule(),
        r.line('ABCDEFGHIJKLMNOPQRSTUVWXYZ 0123456789'),
        r.pair('Grand total', InvoicePdf.money(1234.5), bold: true, size: r.grand),
      ]);

  /// Shop header: name, address, phone, GSTIN, FSSAI, then a rule.
  static List<pw.Widget> _header(_Roll r, CompanySettings co) => [
        r.center(co.companyName ?? '', size: r.title, bold: true),
        if ((co.address ?? '').isNotEmpty) r.center(co.address!),
        if ((co.phone ?? '').isNotEmpty) r.center('Ph: ${co.phone}'),
        if (co.gstEnabled && (co.gstinNo ?? '').isNotEmpty) r.center('GSTIN: ${co.gstinNo}'),
        if ((co.fssaiNo ?? '').isNotEmpty) r.center('FSSAI: ${co.fssaiNo}'),
        r.rule(),
      ];

  static List<pw.Widget> _footer(_Roll r) => [
        pw.SizedBox(height: 4),
        r.center('Thank you, visit again!'),
        r.center('Powered by Vengurlatech', size: r.small),
      ];

  static Future<Uint8List> invoice(Invoice inv, CompanySettings co, PdfPageFormat roll) => _doc(inv.invoiceNo, roll, (r) {
        final ps = co.printSettings;
        final gst = inv.gstApplied;
        final gstCol = gst && !r.narrow;
        final upi = InvoicePdf.upiLink(co, inv);

        // GST rate-wise, from the HSN rows (already split to add up to the invoice).
        final byRate = <num?, List<int>>{}; // rate → [taxable, cgst, sgst, igst]
        if (gst && ps.showHsnSummary) {
          for (final (t, taxable) in InvoicePdf.hsnRows(inv)) {
            final g = byRate.putIfAbsent(t.rate, () => [0, 0, 0, 0]);
            g[0] += taxable;
            g[1] += t.cgst;
            g[2] += t.sgst;
            g[3] += t.igst;
          }
        }
        final rates = byRate.keys.toList()..sort((a, b) => (a ?? 0).compareTo(b ?? 0));

        return [
          ..._header(r, co),
          r.center(inv.title.toUpperCase(), bold: true),
          if (inv.isCancelled) r.center('CANCELLED${inv.cancelReason != null ? ': ${inv.cancelReason}' : ''}', bold: true),
          r.line('Invoice No: ${inv.invoiceNo}'),
          r.line('Date: ${InvoicePdf.dmy(inv.invoiceDate)}'),
          r.line('Bill to: ${inv.buyerName ?? inv.shopName ?? ''}'),
          if ((inv.buyerGstin ?? '').isNotEmpty) r.line('GSTIN: ${inv.buyerGstin}'),
          if (gst && inv.placeOfSupply != null)
            r.line('Place of supply: ${gstStates[inv.placeOfSupply] ?? ''} (${inv.placeOfSupply})'),
          r.gap(),
          r.table(
            ['Item', 'Qty', 'Rate', if (gstCol) 'GST%', 'Amount'],
            [
              for (final i in inv.items)
                [
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text('${i.productName ?? ''}${i.unitLabel.isEmpty ? '' : ' ${i.unitLabel}'}', style: r.style(r.body)),
                    if (gst && (i.hsnCode ?? '').isNotEmpty) pw.Text('HSN ${i.hsnCode}', style: r.style(r.small)),
                    if (i.isFree) pw.Text(i.freeLabel, style: r.style(r.small, bold: true)),
                  ]),
                  r.cell(i.quantityLabel.replaceAll(' + ', '\n+')),
                  r.cell(i.rate == null ? 'FREE' : _amt(i.rate!), bold: i.rate == null),
                  if (gstCol) r.cell(_rate(i.taxRate)),
                  r.cell(_amt(i.totalPrice)),
                ],
            ],
          ),
          r.gap(),
          if (inv.subtotal != null) r.pair('Subtotal', InvoicePdf.money(inv.subtotal!)),
          if ((inv.discountAmount ?? 0) > 0) r.pair('Discount', '- ${InvoicePdf.money(inv.discountAmount!)}'),
          if (inv.cgst > 0) r.pair('CGST', InvoicePdf.money(inv.cgst)),
          if (inv.sgst > 0) r.pair('SGST', InvoicePdf.money(inv.sgst)),
          if (inv.igst > 0) r.pair('IGST', InvoicePdf.money(inv.igst)),
          for (final c in inv.charges) r.pair(c.name, '+ ${InvoicePdf.money(c.amount)}'),
          if ((inv.roundOff ?? 0) != 0)
            r.pair('Round off', '${inv.roundOff! < 0 ? '- ' : '+ '}${InvoicePdf.money(inv.roundOff!.abs())}'),
          r.rule(bold: true),
          r.pair('Grand total', InvoicePdf.money(inv.total), bold: true, size: r.grand),
          r.rule(bold: true),
          if (!inv.isCancelled) ...[
            for (final p in inv.payments) r.pair('Paid (${p.modes})', InvoicePdf.money(p.total)),
            if (inv.payments.isEmpty) r.pair('Paid', InvoicePdf.money(0)),
            r.pair('Balance due', InvoicePdf.money(inv.due), bold: true),
            r.rule(),
          ],
          if (rates.isNotEmpty) ...[
            r.center('GST summary', bold: true),
            r.table(
              inv.isInterstate ? ['GST%', 'Taxable', 'IGST'] : ['GST%', 'Taxable', 'CGST', 'SGST'],
              [
                for (final rate in rates)
                  [
                    r.cell(_rate(rate)),
                    for (final p in inv.isInterstate ? [0, 3] : [0, 1, 2]) r.cell(_amt(toRupees(byRate[rate]![p]))),
                  ],
              ],
              flexFirst: false,
            ),
            r.gap(),
          ],
          if (ps.showTerms && ps.termsText.trim().isNotEmpty) ...[
            r.center('Terms and conditions', size: r.small, bold: true),
            r.center(ps.termsText.trim(), size: r.small),
            r.rule(),
          ],
          if (upi != null) ...[
            pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: upi, width: r.narrow ? 90 : 110, height: r.narrow ? 90 : 110)),
            r.center('Scan to pay ${InvoicePdf.money(inv.total)}', size: r.small),
          ],
          ..._footer(r),
        ];
      });

  /// A credit payment: the bills it settled, then Previous balance, Paid,
  /// TOTAL RECEIVED and Balance after (when the account was known).
  static Future<Uint8List> receipt(Receipt rc, CompanySettings co, PdfPageFormat roll) => _doc(rc.receiptNo, roll, (r) {
        String dm(String? iso) {
          final d = InvoicePdf.dmy(iso ?? '');
          return d.length == 10 ? d.substring(0, 5) : d; // dd-mm
        }

        return [
          ..._header(r, co),
          r.center('PAYMENT RECEIPT', bold: true),
          if (rc.isCancelled) r.center('CANCELLED${rc.cancelReason != null ? ': ${rc.cancelReason}' : ''}', bold: true),
          r.line('Receipt No: ${rc.receiptNo}'),
          r.line('Date: ${InvoicePdf.dmy(rc.receiptDate)}'),
          r.line('Shop: ${rc.shopName ?? ''}'),
          if (rc.empName != null) r.line('Collected by: ${rc.empName}'),
          r.rule(),
          if (rc.settled.isNotEmpty) ...[
            r.center('Settled invoices', bold: true),
            r.table(['Invoice', 'Date', 'Bill', 'Paid'], [
              for (final b in rc.settled) ...[
                [r.cell(b.no, right: false), r.cell(dm(b.date)), r.cell(_amt(b.bill)), r.cell(_amt(b.paid))],
                if (b.due > 0.004) [r.cell(''), r.cell(''), r.cell('Bal due'), r.cell(_amt(b.due))],
              ],
            ]),
            r.gap(),
          ],
          if (rc.previousBalance != null) r.pair('Previous balance', _bal(rc.previousBalance!)),
          for (final t in rc.tenders)
            r.pair('Paid (${tenderModes[t.mode] ?? t.mode}${(t.reference ?? '').isEmpty ? '' : ' ${t.reference}'})', InvoicePdf.money(t.amount)),
          r.rule(bold: true),
          r.pair('TOTAL RECEIVED', InvoicePdf.money(rc.total), bold: true, size: r.grand),
          r.rule(bold: true),
          if (rc.balanceAfter != null) r.pair('Balance after', _bal(rc.balanceAfter!), bold: true),
          if ((rc.notes ?? '').isNotEmpty) r.line('Notes: ${rc.notes}'),
          ..._footer(r),
        ];
      });
}

/// Type sizes and the rows a roll is built from. Sizes are Billing
/// Software's dots at 203 dpi, scaled down a sixth on 58 mm.
class _Roll {
  final bool narrow;
  _Roll(PdfPageFormat f) : narrow = f.width < ThermalPdf.roll(80).width - 1;

  double get fs => narrow ? 0.85 : 1.0;
  double get title => 12 * fs;
  double get body => 8.5 * fs;
  double get small => 7 * fs;
  double get grand => 11 * fs;

  pw.TextStyle style(double size, {bool bold = false}) =>
      pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal, color: PdfColors.black);

  pw.Widget center(String t, {double? size, bool bold = false}) =>
      pw.Text(t, textAlign: pw.TextAlign.center, style: style(size ?? body, bold: bold));

  pw.Widget line(String t) => pw.Text(t, style: style(body));

  pw.Widget rule({bool bold = false}) => pw.Divider(height: 6, thickness: bold ? 1.6 : 0.8, color: PdfColors.black);

  /// Label left, amount right.
  pw.Widget pair(String k, String v, {bool bold = false, double? size}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: pw.Text(k, style: style(size ?? body, bold: bold))),
          pw.SizedBox(width: 4),
          pw.Text(v, style: style(size ?? body, bold: bold)),
        ]),
      );

  pw.Widget cell(String t, {bool right = true, bool bold = false}) =>
      pw.Text(t, textAlign: right ? pw.TextAlign.right : pw.TextAlign.left, style: style(body, bold: bold));

  /// A grid, as Billing Software's bill table: an outer border, a line between
  /// columns and under every row, and a heavier one under the bold head.
  /// Numbers take their widest value and the first column the rest.
  pw.Widget table(List<String> head, List<List<pw.Widget>> rows, {bool flexFirst = true}) => pw.Table(
        border: pw.TableBorder.all(width: 0.8),
        columnWidths: {
          for (var c = 0; c < head.length; c++)
            c: c == 0 && flexFirst ? const pw.FlexColumnWidth() : const pw.IntrinsicColumnWidth(),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 1.6))),
            children: [
              for (var c = 0; c < head.length; c++)
                _pad(pw.Text(head[c], textAlign: c == 0 ? pw.TextAlign.left : pw.TextAlign.center, style: style(body, bold: true))),
            ],
          ),
          for (final row in rows) pw.TableRow(children: [for (final w in row) _pad(w)]),
        ],
      );

  pw.Widget _pad(pw.Widget w) => pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 2.5, vertical: 2.5), child: w);

  /// The space around a table (its own border is the rule).
  pw.Widget gap() => pw.SizedBox(height: 4);
}
