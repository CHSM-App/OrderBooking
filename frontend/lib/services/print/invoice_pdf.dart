import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:order_booking_app/core/amount_words.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/orders.dart';

/// Invoices and order slips on A4 or A5 (FEATURE_PLAN Phase 3), laid out
/// after Billing Software's invoice_pdf.dart. The figures are the server's
/// (or, for a van sale not yet synced, core/money.dart's); nothing is
/// recomputed here except the HSN rows' split.
///
/// Built-in Helvetica keeps printing offline; it has no ₹, so money is "Rs.".
/// ponytail: Devanagari falls back to Noto without shaping (conjuncts and
/// matras may print out of order); port Billing's ShapedText if shops'
/// names are often in Marathi.
class InvoicePdf {
  static pw.Font? _devanagari;

  static Future<pw.ThemeData> theme() async {
    _devanagari ??= pw.Font.ttf(await rootBundle.load('asset/fonts/NotoSansDevanagari-Regular.ttf'));
    return pw.ThemeData.withFont(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      italic: pw.Font.helveticaOblique(),
      fontFallback: [_devanagari!],
    );
  }

  static bool isA5(PdfPageFormat f) => f.width < PdfPageFormat.a4.width - 1;

  static String money(num v) => 'Rs.${v.toStringAsFixed(2)}';
  static String _amt(num v) => v.toStringAsFixed(2);
  static String _rate(num? r) => r == null ? '' : (r % 1 == 0 ? '${r.toInt()}' : '$r');
  static String dmy(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}-${two(d.month)}-${d.year}';
  }

  static pw.MultiPage _page(PdfPageFormat format, pw.ThemeData theme, String runningTitle, List<pw.Widget> body) =>
      pw.MultiPage(
        pageFormat: format,
        theme: theme,
        margin: pw.EdgeInsets.fromLTRB(isA5(format) ? 16 : 24, 20, isA5(format) ? 16 : 24, 16),
        header: (c) => c.pageNumber == 1
            ? pw.SizedBox()
            : pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 6),
                child: pw.Text('$runningTitle (continued)', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
              ),
        footer: (c) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}  |  Powered by Vengurlatech',
              style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600, fontStyle: pw.FontStyle.italic)),
        ),
        build: (_) => body,
      );

  // ── Shared pieces (order slips and, later, receipts and statements) ───────

  /// The company block beside the document's number and date.
  static pw.Widget header(CompanySettings co, List<(String, String)> facts, {Uint8List? logo}) {
    const small = pw.TextStyle(fontSize: 9);
    final showLogo = logo != null && co.printSettings.showLogo;
    return pw.Table(
      border: pw.TableBorder.all(width: 0.8),
      columnWidths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)},
      children: [
        pw.TableRow(children: [
          pw.Padding(
            padding: const pw.EdgeInsets.all(8),
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              if (showLogo) ...[pw.Image(pw.MemoryImage(logo), width: 52, height: 52), pw.SizedBox(width: 8)],
              pw.Expanded(
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(co.companyName ?? '', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                  if ((co.address ?? '').isNotEmpty) pw.Text(co.address!, style: small),
                  if ((co.phone ?? '').isNotEmpty) pw.Text('Ph: ${co.phone}', style: small),
                  if (co.gstEnabled && (co.gstinNo ?? '').isNotEmpty) pw.Text('GSTIN: ${co.gstinNo}', style: small),
                  if ((co.fssaiNo ?? '').isNotEmpty) pw.Text('FSSAI: ${co.fssaiNo}', style: small),
                ]),
              ),
            ]),
          ),
          pw.Column(children: [
            for (var i = 0; i < facts.length; i++)
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(6),
                decoration: i == facts.length - 1
                    ? null
                    : const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.8))),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(facts[i].$1, style: const pw.TextStyle(fontSize: 8)),
                  pw.Text(facts[i].$2, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                ]),
              ),
          ]),
        ]),
      ],
    );
  }

  static pw.Widget partyBox(String label, List<String?> lines) {
    final shown = [for (final l in lines) if ((l ?? '').trim().isNotEmpty) l!.trim()];
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(8),
      decoration: const pw.BoxDecoration(
          border: pw.Border(left: pw.BorderSide(width: 0.8), right: pw.BorderSide(width: 0.8), bottom: pw.BorderSide(width: 0.8))),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(label, style: const pw.TextStyle(fontSize: 8)),
        for (var i = 0; i < shown.length; i++)
          pw.Text(shown[i], style: i == 0 ? pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold) : const pw.TextStyle(fontSize: 9)),
      ]),
    );
  }

  static pw.Widget _cell(String t, {bool bold = false, bool right = false, bool center = false, double size = 8.5}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        child: pw.Text(t,
            textAlign: right ? pw.TextAlign.right : (center ? pw.TextAlign.center : pw.TextAlign.left),
            style: pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
      );

  /// A grid whose first row repeats on every page.
  static pw.Widget grid(List<String> head, List<List<String>> rows, {required Set<int> right, int flexColumn = 1, List<String>? foot}) {
    return pw.Table(
      border: pw.TableBorder.all(width: 0.5),
      columnWidths: {
        for (var c = 0; c < head.length; c++) c: c == flexColumn ? const pw.FlexColumnWidth() : const pw.IntrinsicColumnWidth(),
      },
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: [for (var c = 0; c < head.length; c++) _cell(head[c], bold: true, right: right.contains(c))],
        ),
        for (final r in rows) pw.TableRow(children: [for (var c = 0; c < r.length; c++) _cell(r[c], right: right.contains(c))]),
        if (foot != null)
          pw.TableRow(children: [for (var c = 0; c < foot.length; c++) _cell(foot[c], bold: true, right: right.contains(c))]),
      ],
    );
  }

  static pw.Widget _totRow(String k, String v, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(k, style: pw.TextStyle(fontSize: bold ? 11 : 9.5, fontWeight: bold ? pw.FontWeight.bold : null))),
          pw.SizedBox(width: 6),
          pw.Text(v, style: pw.TextStyle(fontSize: bold ? 11 : 9.5, fontWeight: bold ? pw.FontWeight.bold : null)),
        ]),
      );

  // ── Invoice ──────────────────────────────────────────────────────────────

  /// HSN-wise rows (per code and rate, charges with a rate as "Charges"),
  /// split so they add up to the invoice's CGST/SGST/IGST.
  static List<(TaxRow, int taxable)> hsnRows(Invoice inv) {
    final groups = <String, (TaxRow, int)>{};
    void add(String code, num? rate, num taxable, num tax) {
      final k = '$code|$rate';
      final g = groups[k];
      groups[k] = (TaxRow(code, rate, (g?.$1.tax ?? 0) + toPaise(tax)), (g?.$2 ?? 0) + toPaise(taxable));
    }

    for (final i in inv.items) {
      if (i.taxAmount != 0 || i.taxRate != null) add(i.hsnCode ?? '', i.taxRate, i.taxableAmount, i.taxAmount);
    }
    for (final c in inv.charges) {
      if (c.taxRate != null) add('Charges', c.taxRate, c.amount, c.tax);
    }
    final rows = groups.values.toList();
    splitTax([for (final r in rows) r.$1], inv.isInterstate);
    return rows;
  }

  /// UPI payment link with the amount filled in, for the QR.
  static String? upiLink(CompanySettings co, Invoice inv) {
    if (!co.printSettings.showUpiQr || (co.upiId ?? '').isEmpty || inv.isCancelled) return null;
    return Uri(scheme: 'upi', host: 'pay', queryParameters: {
      'pa': co.upiId!,
      'pn': co.companyName ?? '',
      'am': inv.total.toStringAsFixed(2),
      'cu': 'INR',
      'tn': inv.invoiceNo,
    }).toString();
  }

  /// The payment QR as a PNG card: company name, QR, UPI ID. With [amount]
  /// (a payment being taken) the QR asks for it and the card shows it.
  static Future<Uint8List> upiQrPng(CompanySettings co, {double? amount}) async {
    final link = Uri(scheme: 'upi', host: 'pay', queryParameters: {
      'pa': co.upiId!,
      'pn': co.companyName ?? '',
      if (amount != null) 'am': amount.toStringAsFixed(2),
      'cu': 'INR',
    }).toString();
    final doc = pw.Document(theme: await theme());
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(260, amount == null ? 330 : 360, marginAll: 20),
      build: (_) => pw.Column(children: [
        pw.Text(co.companyName ?? '', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
        if (amount != null) ...[
          pw.SizedBox(height: 8),
          pw.Text(money(amount), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        ],
        pw.SizedBox(height: 12),
        pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: link, width: 200, height: 200),
        pw.SizedBox(height: 12),
        pw.Text(co.upiId!, style: const pw.TextStyle(fontSize: 11)),
        pw.Text('Scan with any UPI app', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
      ]),
    ));
    final page = await Printing.raster(await doc.save(), dpi: 216).first;
    return page.toPng();
  }

  static Future<Uint8List> invoice(Invoice inv, CompanySettings co, PdfPageFormat format, {Uint8List? logo}) async {
    final doc = pw.Document(title: inv.invoiceNo);
    doc.addPage(_page(format, await theme(), inv.invoiceNo, _invoiceBody(inv, co, isA5(format), logo)));
    return doc.save();
  }

  static List<pw.Widget> _invoiceBody(Invoice inv, CompanySettings co, bool a5, Uint8List? logo) {
    final ps = co.printSettings;
    final gst = inv.gstApplied;
    final showMrp = ps.showMrp && !a5 && inv.items.any((i) => i.mrp != null);
    final anyDisc = inv.items.any((i) => i.discountAmount > 0);
    // A free line says why: "Offer: <scheme>" or "Free".
    String name(InvoiceItem i) =>
        '${i.productName ?? ''}${i.unitLabel.isEmpty ? '' : ' ${i.unitLabel}'}${i.isFree ? '\n${i.freeLabel}' : ''}';

    // A4: Sr, Item, HSN, Qty, MRP, Rate, Disc, Taxable, GST %, Tax, Amount.
    // A5: Item, HSN, Qty, Rate, Disc, Taxable, GST %, Amount.
    // A free line prints its rate and only the Amount (0.00) among the figures.
    final cols = <(String, String Function(int, InvoiceItem), bool right)>[
      if (!a5) ('Sr', (n, _) => '${n + 1}', false),
      ('Item', (_, i) => name(i), false),
      if (gst) ('HSN', (_, i) => i.hsnCode ?? '', false),
      ('Qty', (_, i) => i.quantityLabel, true),
      if (showMrp) ('MRP', (_, i) => i.mrp == null ? '' : _amt(i.mrp!), true),
      ('Rate', (_, i) => i.rate == null ? 'FREE' : _amt(i.rate!), true),
      if (anyDisc) ('Disc', (_, i) => i.discountAmount > 0 ? _amt(i.discountAmount) : '', true),
      if (gst) ('Taxable', (_, i) => i.isFree ? '' : _amt(i.taxableAmount), true),
      if (gst) ('GST %', (_, i) => _rate(i.taxRate), true),
      if (!a5 && gst) ('Tax', (_, i) => i.isFree ? '' : _amt(i.taxAmount), true),
      ('Amount', (_, i) => _amt(i.totalPrice), true),
    ];
    final itemCol = cols.indexWhere((c) => c.$1 == 'Item');
    final foot = List.filled(cols.length, '')..[itemCol] = 'Total';
    foot[cols.length - 1] = _amt(inv.items.fold<double>(0, (s, i) => s + i.totalPrice));
    final taxableCol = cols.indexWhere((c) => c.$1 == 'Taxable');
    if (taxableCol >= 0) foot[taxableCol] = _amt(inv.items.fold<double>(0, (s, i) => s + i.taxableAmount));
    final taxCol = cols.indexWhere((c) => c.$1 == 'Tax');
    if (taxCol >= 0) foot[taxCol] = _amt(inv.items.fold<double>(0, (s, i) => s + i.taxAmount));

    final hsn = gst && ps.showHsnSummary ? hsnRows(inv) : const <(TaxRow, int)>[];
    final upi = upiLink(co, inv);
    final bank = ps.bank;
    final bankLines = ps.showBank
        ? [
            if (bank.accountName.isNotEmpty) 'A/c name: ${bank.accountName}',
            if (bank.accountNo.isNotEmpty) 'A/c no: ${bank.accountNo}',
            if (bank.bankName.isNotEmpty) '${bank.bankName}${bank.branch.isNotEmpty ? ', ${bank.branch}' : ''}',
            if (bank.ifsc.isNotEmpty) 'IFSC: ${bank.ifsc}',
          ]
        : const <String>[];

    return [
      pw.Center(child: pw.Text(inv.title, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
      if (inv.isCancelled)
        pw.Center(
          child: pw.Text('CANCELLED${inv.cancelReason != null ? ': ${inv.cancelReason}' : ''}',
              style: pw.TextStyle(fontSize: 11, color: PdfColors.red, fontWeight: pw.FontWeight.bold)),
        ),
      pw.SizedBox(height: 6),
      header(co, [
        ('Invoice No.', inv.invoiceNo),
        ('Date', dmy(inv.invoiceDate)),
        if (gst && inv.placeOfSupply != null) ('Place of supply', '${gstStates[inv.placeOfSupply] ?? ''} (${inv.placeOfSupply})'),
      ], logo: logo),
      partyBox('Bill To', [
        inv.buyerName ?? inv.shopName,
        inv.buyerAddress,
        if ((inv.buyerMobile ?? '').isNotEmpty) 'Contact No.: ${inv.buyerMobile}',
        if ((inv.buyerGstin ?? '').isNotEmpty) 'GSTIN: ${inv.buyerGstin}',
      ]),
      pw.SizedBox(height: 6),
      grid(
        [for (final c in cols) c.$1],
        [
          for (var n = 0; n < inv.items.length; n++) [for (final c in cols) c.$2(n, inv.items[n])],
        ],
        right: {for (var c = 0; c < cols.length; c++) if (cols[c].$3) c},
        flexColumn: itemCol,
        foot: foot,
      ),
      pw.SizedBox(height: 8),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          flex: 3,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('Amount in words', style: const pw.TextStyle(fontSize: 8)),
            pw.Text(amountToWords(inv.total), style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
            if (upi != null) ...[
              pw.SizedBox(height: 8),
              pw.Row(children: [
                pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: upi, width: a5 ? 60 : 72, height: a5 ? 60 : 72),
                pw.SizedBox(width: 6),
                pw.Text('Scan to pay\n${money(inv.total)}', style: const pw.TextStyle(fontSize: 8)),
              ]),
            ],
          ]),
        ),
        pw.SizedBox(width: 10),
        pw.Expanded(
          flex: 2,
          child: pw.Container(
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6)),
            child: pw.Column(children: [
              if (inv.subtotal != null) _totRow('Subtotal', money(inv.subtotal!)),
              if ((inv.discountAmount ?? 0) > 0) _totRow('Discount', '- ${money(inv.discountAmount!)}'),
              if (gst) _totRow('Taxable', money(inv.taxableAmount)),
              if (inv.cgst > 0) _totRow('CGST', money(inv.cgst)),
              if (inv.sgst > 0) _totRow('SGST', money(inv.sgst)),
              if (inv.igst > 0) _totRow('IGST', money(inv.igst)),
              for (final c in inv.charges) _totRow(c.name, '+ ${money(c.amount)}'),
              if ((inv.roundOff ?? 0) != 0)
                _totRow('Round off', '${inv.roundOff! < 0 ? '- ' : '+ '}${money(inv.roundOff!.abs())}'),
              pw.Container(height: 0.6, color: PdfColors.black),
              _totRow('Total', money(inv.total), bold: true),
              // Every invoice shows what is owed; on credit, all of it.
              if (!inv.isCancelled) ...[
                for (final p in inv.payments) _totRow('Paid (${p.modes})', money(p.total)),
                if (inv.payments.isEmpty) _totRow('Paid', money(0)),
                _totRow('Balance due', money(inv.due), bold: true),
              ],
            ]),
          ),
        ),
      ]),
      if (hsn.isNotEmpty) ...[
        pw.SizedBox(height: 8),
        grid(
          inv.isInterstate
              ? ['HSN/SAC', 'Taxable', 'IGST %', 'IGST', 'Total tax']
              : ['HSN/SAC', 'Taxable', 'CGST %', 'CGST', 'SGST %', 'SGST', 'Total tax'],
          [
            for (final (r, taxable) in hsn)
              inv.isInterstate
                  ? [r.key, _amt(toRupees(taxable)), _rate(r.rate), _amt(toRupees(r.igst)), _amt(toRupees(r.tax))]
                  : [
                      r.key,
                      _amt(toRupees(taxable)),
                      _rate((r.rate ?? 0) / 2),
                      _amt(toRupees(r.cgst)),
                      _rate((r.rate ?? 0) / 2),
                      _amt(toRupees(r.sgst)),
                      _amt(toRupees(r.tax)),
                    ],
          ],
          right: inv.isInterstate ? {1, 2, 3, 4} : {1, 2, 3, 4, 5, 6},
          flexColumn: 0,
        ),
      ],
      pw.SizedBox(height: 14),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if (bankLines.isNotEmpty) ...[
              pw.Text('Bank details', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
              for (final l in bankLines) pw.Text(l, style: const pw.TextStyle(fontSize: 8.5)),
              pw.SizedBox(height: 6),
            ],
            if (ps.showTerms && ps.termsText.trim().isNotEmpty) ...[
              pw.Text('Terms and conditions', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
              pw.Text(ps.termsText, style: const pw.TextStyle(fontSize: 8.5)),
            ],
          ]),
        ),
        if (ps.showSignature)
          pw.Container(
            width: a5 ? 120 : 160,
            height: 56,
            padding: const pw.EdgeInsets.all(4),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6)),
            child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('For ${co.companyName ?? ''}', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
              pw.Text('Authorised signatory', style: const pw.TextStyle(fontSize: 7.5)),
            ]),
          ),
      ]),
    ];
  }

  // ── Receipt, credit note, statement (Phase 4) ─────────────────────────────

  static pw.Widget _cancelled(bool cancelled, String? reason) => cancelled
      ? pw.Center(
          child: pw.Text('CANCELLED${reason != null ? ': $reason' : ''}',
              style: pw.TextStyle(fontSize: 11, color: PdfColors.red, fontWeight: pw.FontWeight.bold)),
        )
      : pw.SizedBox();

  static pw.Widget _signature(CompanySettings co, bool a5) => co.printSettings.showSignature
      ? pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: a5 ? 120 : 160,
            height: 56,
            padding: const pw.EdgeInsets.all(4),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6)),
            child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('For ${co.companyName ?? ''}', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
              pw.Text('Authorised signatory', style: const pw.TextStyle(fontSize: 7.5)),
            ]),
          ),
        )
      : pw.SizedBox();

  static pw.Widget _totals(List<(String, String)> rows) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Container(
          width: 200,
          decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6)),
          child: pw.Column(children: [
            for (var i = 0; i < rows.length; i++) _totRow(rows[i].$1, rows[i].$2, bold: i == rows.length - 1),
          ]),
        ),
      );

  static Future<Uint8List> _one(String title, PdfPageFormat format, List<pw.Widget> body) async {
    final doc = pw.Document(title: title);
    doc.addPage(_page(format, await theme(), title, body));
    return doc.save();
  }

  static Future<Uint8List> receipt(Receipt r, CompanySettings co, PdfPageFormat format, {Uint8List? logo}) => _one(
        r.receiptNo,
        format,
        [
          pw.Center(child: pw.Text('Payment Receipt', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
          _cancelled(r.isCancelled, r.cancelReason),
          pw.SizedBox(height: 6),
          header(co, [
            ('Receipt No.', r.receiptNo),
            ('Date', dmy(r.receiptDate)),
            if (r.empName != null) ('Collected by', r.empName!),
          ], logo: logo),
          partyBox('Received from', [r.shopName]),
          pw.SizedBox(height: 6),
          grid(
            ['Mode', 'Reference', 'Amount'],
            [
              for (final t in r.tenders)
                [
                  tenderModes[t.mode] ?? t.mode,
                  '${t.reference ?? ''}${t.chequeDate != null ? ' (${dmy(t.chequeDate!)})' : ''}',
                  _amt(t.amount),
                ],
            ],
            right: {2},
            foot: ['Total', '', _amt(r.total)],
          ),
          pw.SizedBox(height: 8),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('Amount in words', style: const pw.TextStyle(fontSize: 8)),
                pw.Text(amountToWords(r.total), style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                if ((r.notes ?? '').isNotEmpty) pw.Text('Notes: ${r.notes}', style: const pw.TextStyle(fontSize: 9)),
              ]),
            ),
            // The shop's account around this payment, when known (as /r/:token).
            if (r.previousBalance != null && r.balanceAfter != null) ...[
              pw.SizedBox(width: 10),
              _totals([
                ('Previous balance', money(r.previousBalance!)),
                ('Paid${r.tenders.isEmpty ? '' : ' (${r.modes})'}', '- ${money(r.total)}'),
                ('Balance after', money(r.balanceAfter!)),
              ]),
            ],
          ]),
          if (r.settled.isNotEmpty) ...[
            pw.SizedBox(height: 8),
            pw.Text('Settled invoices', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 2),
            grid(
              ['Invoice', 'Date', 'Bill', 'Paid', 'Due'],
              [
                for (final b in r.settled) [b.no, b.date == null ? '' : dmy(b.date!), _amt(b.bill), _amt(b.paid), _amt(b.due)],
              ],
              right: {2, 3, 4},
              flexColumn: 0,
            ),
          ],
          pw.SizedBox(height: 14),
          _signature(co, isA5(format)),
        ],
      );

  static Future<Uint8List> creditNote(CreditNote cn, CompanySettings co, PdfPageFormat format, {Uint8List? logo}) {
    final gst = cn.gstApplied;
    return _one(cn.cnNo, format, [
      pw.Center(child: pw.Text('Credit Note', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
      _cancelled(cn.isCancelled, cn.cancelReason),
      pw.SizedBox(height: 6),
      header(co, [
        ('Credit Note No.', cn.cnNo),
        ('Date', dmy(cn.cnDate)),
        if (cn.invoiceNo != null) ('Against invoice', '${cn.invoiceNo}${cn.invoiceDate != null ? ' (${dmy(cn.invoiceDate!)})' : ''}'),
      ], logo: logo),
      partyBox('Issued to', [cn.shopName, cn.buyerAddress, if ((cn.buyerGstin ?? '').isNotEmpty) 'GSTIN: ${cn.buyerGstin}']),
      pw.SizedBox(height: 6),
      grid(
        ['Item', 'Qty', if (gst) 'Taxable', if (gst) 'GST %', if (gst) 'Tax', 'Amount'],
        [
          for (final i in cn.items)
            [
              i.productName ?? '',
              i.quantityLabel,
              if (gst) _amt(i.taxableAmount),
              if (gst) _rate(i.taxRate),
              if (gst) _amt(i.taxAmount),
              _amt(i.totalPrice),
            ],
        ],
        right: gst ? {1, 2, 3, 4, 5} : {1, 2},
        flexColumn: 0,
      ),
      pw.SizedBox(height: 8),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('Amount in words', style: const pw.TextStyle(fontSize: 8)),
            pw.Text(amountToWords(cn.total), style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text(
                'Reason: ${returnReasons[cn.reason] ?? cn.reason} | '
                '${cn.settleMode == 'refund' ? 'Refunded (${tenderModes[cn.refundMode] ?? cn.refundMode})' : 'Adjusted against the balance'}',
                style: const pw.TextStyle(fontSize: 9)),
            if ((cn.notes ?? '').isNotEmpty) pw.Text('Notes: ${cn.notes}', style: const pw.TextStyle(fontSize: 9)),
          ]),
        ),
        pw.SizedBox(width: 10),
        _totals([
          if (gst) ('Taxable', money(cn.taxableAmount)),
          if (cn.cgst > 0) ('CGST', money(cn.cgst)),
          if (cn.sgst > 0) ('SGST', money(cn.sgst)),
          if (cn.igst > 0) ('IGST', money(cn.igst)),
          ('Total', money(cn.total)),
        ]),
      ]),
      pw.SizedBox(height: 14),
      _signature(co, isA5(format)),
    ]);
  }

  static const _kindLabel = {'invoice': 'Invoice', 'receipt': 'Payment', 'credit_note': 'Credit note'};

  /// A shop's statement: opening balance, entries with a running balance, closing.
  static Future<Uint8List> statement(ShopStatement s, CompanySettings co, PdfPageFormat format, {Uint8List? logo}) {
    String bal(double v) => v < 0 ? '${_amt(-v)} Cr' : _amt(v);
    final period = s.from == null && s.to == null
        ? 'All entries'
        : '${s.from != null ? dmy(s.from!) : 'Start'} to ${s.to != null ? dmy(s.to!) : 'today'}';
    return _one('Statement ${s.shopName}', format, [
      pw.Center(child: pw.Text('Statement of Account', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
      pw.SizedBox(height: 6),
      header(co, [('Period', period), ('Balance today', bal(s.balance))], logo: logo),
      partyBox('Shop', [
        s.shopName,
        s.shop['address'] as String?,
        if ((s.shop['mobile_no'] as String? ?? '').isNotEmpty) 'Contact No.: ${s.shop['mobile_no']}',
        if ((s.shop['gstin'] as String? ?? '').isNotEmpty) 'GSTIN: ${s.shop['gstin']}',
      ]),
      pw.SizedBox(height: 6),
      grid(
        ['Date', 'Entry', 'No.', 'Debit', 'Credit', 'Balance'],
        [
          ['', 'Opening balance', '', '', '', bal(s.opening)],
          for (final r in s.rows)
            [
              dmy(r.date),
              _kindLabel[r.kind] ?? r.kind,
              r.no,
              r.debit > 0 ? _amt(r.debit) : '',
              r.credit > 0 ? _amt(r.credit) : '',
              bal(r.balance),
            ],
        ],
        right: {3, 4, 5},
        flexColumn: 2,
        foot: [
          '',
          'Closing balance',
          '',
          _amt(s.rows.fold<double>(0, (a, r) => a + r.debit)),
          _amt(s.rows.fold<double>(0, (a, r) => a + r.credit)),
          bal(s.closing),
        ],
      ),
      pw.SizedBox(height: 6),
      pw.Text('"Cr" is an advance: paid more than owed.', style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700)),
    ]);
  }

  // ── Order slip (replaces the old order_printPdf.dart layout) ─────────────

  static Future<Uint8List> orderSlips(List<Order> orders, List<int> numbers, CompanySettings co, PdfPageFormat format,
      {Uint8List? logo}) async {
    final doc = pw.Document(title: 'Orders');
    final t = await theme();
    for (var n = 0; n < orders.length; n++) {
      doc.addPage(_page(format, t, 'Order #${numbers[n]}', _orderBody(orders[n], numbers[n], co, logo)));
    }
    return doc.save();
  }

  static List<pw.Widget> _orderBody(Order o, int number, CompanySettings co, Uint8List? logo) {
    final gst = o.items.any((i) => (i.taxAmount ?? 0) > 0);
    final anyDisc = o.items.any((i) => (i.discountTotal ?? 0) > 0);
    return [
      pw.Center(child: pw.Text('Order Slip', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
      pw.SizedBox(height: 6),
      header(co, [
        ('Order No.', '#$number'),
        ('Date', dmy(o.orderDate)),
        if (o.empName != null) ('Salesperson', o.empName!),
      ], logo: logo),
      partyBox('Shop', [o.shopNamep, o.ownerName, o.address, if ((o.mobileNo ?? '').isNotEmpty) 'Contact No.: ${o.mobileNo}']),
      pw.SizedBox(height: 6),
      grid(
        ['#', 'Item', 'Qty', 'Rate', if (anyDisc) 'Disc', if (gst) 'GST', 'Amount'],
        [
          for (var n = 0; n < o.items.length; n++)
            [
              '${n + 1}',
              o.items[n].productName ?? '',
              o.items[n].quantityLabel,
              o.items[n].isFree ? 'FREE' : _amt(o.items[n].price),
              if (anyDisc) (o.items[n].discountTotal ?? 0) > 0 ? _amt(o.items[n].discountTotal!) : '',
              if (gst) _amt(o.items[n].taxAmount ?? 0),
              _amt(o.items[n].totalPrice),
            ],
        ],
        right: {2, 3, 4, 5, 6},
        foot: ['', 'Total', '', '', if (anyDisc) '', if (gst) _amt(o.taxAmount ?? 0), _amt(o.totalPrice)],
      ),
      if ((o.notes ?? '').isNotEmpty) ...[
        pw.SizedBox(height: 8),
        pw.Text('Notes: ${o.notes}', style: const pw.TextStyle(fontSize: 9)),
      ],
      pw.SizedBox(height: 8),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Total ${money(o.totalPrice)}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      ),
    ];
  }
}
