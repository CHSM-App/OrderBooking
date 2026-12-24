import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/presentation/providers/usecase_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/screens/print_preview_screen.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';
import 'package:pdf/pdf.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

// Shop accounts (FEATURE_PLAN Phase 4): balance, collecting payments, the
// statement, returns, and the admin's outstanding list. Balances need the
// server; collecting a payment works offline (the phone's R<emp> series).

const _kOrange = Color(0xFFE8720C);
const _kRed = Color(0xFFDC2626);
const _kGreen = Color(0xFF16A34A);

String _money(double v) => '₹${v.toStringAsFixed(2)}';
String _bal(double v) => v < 0 ? '${_money(-v)} advance' : _money(v);
String _today() => nowIst().toIso8601String().substring(0, 10);
String _d(String iso) => iso.length >= 10 ? iso.substring(0, 10) : iso;
String _fyStart() {
  final t = nowIst();
  return '${t.month < 4 ? t.year - 1 : t.year}-04-01';
}

/// The admin at the office (not in Field work) numbers from the office series.
bool _office(WidgetRef ref) {
  final t = ref.read(tokenProvider);
  return t.roleId == 1 && !t.fieldMode;
}

void _snack(BuildContext context, String text, {bool error = false}) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? _kRed : _kGreen));

Future<String?> _askReason(BuildContext context, String title, String hint) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        maxLength: 200,
        autofocus: true,
        decoration: InputDecoration(labelText: 'Reason', hintText: hint, border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')),
        TextButton(
          onPressed: () => c.text.trim().isEmpty ? null : Navigator.pop(d, true),
          child: const Text('Cancel it', style: TextStyle(color: _kRed)),
        ),
      ],
    ),
  );
  final text = c.text.trim();
  c.dispose();
  return ok == true && text.isNotEmpty ? text : null;
}

Future<void> _printReceipt(BuildContext context, WidgetRef ref, Receipt r) => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PrintPreviewScreen(
          title: r.receiptNo,
          fileName: '${r.receiptNo.replaceAll('/', '-')}.pdf',
          build: (f, logo) => InvoicePdf.receipt(r, ref.read(settingsProvider), f, logo: logo),
          shareLink: r.receiptToken == null ? null : '${baseUrl}r/${r.receiptToken}',
        ),
      ),
    );

Future<void> _printCreditNote(BuildContext context, WidgetRef ref, CreditNote cn) => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PrintPreviewScreen(
          title: cn.cnNo,
          fileName: '${cn.cnNo.replaceAll('/', '-')}.pdf',
          build: (f, logo) => InvoicePdf.creditNote(cn, ref.read(settingsProvider), f, logo: logo),
          shareLink: cn.receiptToken == null ? null : '${baseUrl}cn/${cn.receiptToken}',
        ),
      ),
    );

// ── The card on a shop's screen ──────────────────────────────────────────────

/// Balance and the account actions for one shop. Shown while invoicing is on.
class ShopAccountCard extends ConsumerStatefulWidget {
  final ShopDetails shop;
  const ShopAccountCard({super.key, required this.shop});

  @override
  ConsumerState<ShopAccountCard> createState() => _ShopAccountCardState();
}

class _ShopAccountCardState extends ConsumerState<ShopAccountCard> {
  Future<ShopStatement>? _statement;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final id = widget.shop.shopId;
    if (id == null || id == 0) return;
    setState(() => _statement = ref.read(invoiceProvider.notifier).statement(id));
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    if (!settings.invoicingEnabled || (widget.shop.shopId ?? 0) == 0) return const SizedBox.shrink();
    final canReturn = _office(ref) || settings.vanSalesEnabled;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.account_balance_wallet_outlined, color: _kOrange),
            const SizedBox(width: 8),
            const Text('Balance', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            FutureBuilder<ShopStatement>(
              future: _statement,
              builder: (_, snap) {
                if (snap.hasError) return const Text('Offline', style: TextStyle(color: Colors.black45));
                final s = snap.data;
                if (s == null) return const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2));
                final over = s.creditLimit != null && s.balance > s.creditLimit!;
                return Text(_bal(s.balance),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: over ? _kRed : null));
              },
            ),
          ]),
          if (widget.shop.creditLimit != null)
            Text('Credit limit ${_money(widget.shop.creditLimit!)}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _kOrange),
              onPressed: () => _open(CollectPaymentScreen(shop: widget.shop)),
              icon: const Icon(Icons.payments_outlined, size: 18),
              label: const Text('Collect payment'),
            ),
            OutlinedButton.icon(
              onPressed: () => _open(StatementScreen(shopId: widget.shop.shopId!, shopName: widget.shop.shopName ?? '')),
              icon: const Icon(Icons.receipt_outlined, size: 18),
              label: const Text('Statement'),
            ),
            if (canReturn)
              OutlinedButton.icon(
                onPressed: () => _open(ReturnGoodsScreen(shop: widget.shop)),
                icon: const Icon(Icons.assignment_return_outlined, size: 18),
                label: const Text('Return goods'),
              ),
          ]),
        ]),
      ),
    );
  }
}

// ── Collect payment ──────────────────────────────────────────────────────────

class _TenderDraft {
  String mode = 'cash';
  final amount = TextEditingController();
  final reference = TextEditingController();
  String? chequeDate;
}

/// A payment from a shop, split over cash / UPI / cheque... Field staff can
/// collect offline: the number comes from the phone and it syncs later.
class CollectPaymentScreen extends ConsumerStatefulWidget {
  final ShopDetails shop;
  const CollectPaymentScreen({super.key, required this.shop});

  @override
  ConsumerState<CollectPaymentScreen> createState() => _CollectPaymentScreenState();
}

class _CollectPaymentScreenState extends ConsumerState<CollectPaymentScreen> {
  final _tenders = [_TenderDraft()];
  final _notes = TextEditingController();
  bool _saving = false;

  double get _total => _tenders.fold(0, (s, t) => s + (double.tryParse(t.amount.text.trim()) ?? 0));

  Future<void> _save() async {
    final tenders = [
      for (final t in _tenders)
        if ((double.tryParse(t.amount.text.trim()) ?? 0) > 0)
          {
            'mode': t.mode,
            'amount': double.parse(t.amount.text.trim()),
            if (t.reference.text.trim().isNotEmpty) 'reference': t.reference.text.trim(),
            if (t.mode == 'cheque' && t.chequeDate != null) 'cheque_date': t.chequeDate,
          },
    ];
    if (tenders.isEmpty) return _snack(context, 'Enter an amount.', error: true);
    final notes = _notes.text.trim();
    final shopId = widget.shop.shopId!;
    setState(() => _saving = true);
    try {
      final invoices = ref.read(invoiceProvider.notifier);
      final Receipt receipt;
      if (_office(ref)) {
        final id = await invoices.createReceipt({'shop_id': shopId, 'tenders': tenders, if (notes.isNotEmpty) 'notes': notes});
        receipt = await invoices.receipt(id);
      } else {
        final no = await invoices.takeNextNumber('receipt');
        final date = _today();
        final payload = {
          'client_receipt_id': const Uuid().v4(),
          'receipt_no': no,
          'receipt_date': date,
          'shop_id': shopId,
          'tenders': tenders,
          if (notes.isNotEmpty) 'notes': notes,
        };
        await invoices.queueVanSale(QueuedInvoice(
          kind: 'receipt',
          localId: payload['client_receipt_id'] as String,
          invoiceNo: no,
          shopName: widget.shop.shopName,
          invoiceDate: date,
          total: _total,
          payload: payload,
          status: 'pending',
        ));
        receipt = Receipt(
          receiptId: 0,
          receiptNo: no,
          receiptDate: date,
          shopId: shopId,
          shopName: widget.shop.shopName,
          empName: ref.read(adminloginViewModelProvider).name,
          total: _total,
          notes: notes.isEmpty ? null : notes,
          tenders: [for (final t in tenders) ReceiptTender.fromJson(t)],
        );
      }
      if (!mounted) return;
      _snack(context, 'Payment ${receipt.receiptNo} recorded');
      await _printReceipt(context, ref, receipt);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, e is StateError ? e.message : errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final amountFormat = [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))];
    return Scaffold(
      appBar: AppBar(title: Text('Collect from ${widget.shop.shopName ?? ''}'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final t in _tenders)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: t.mode,
                      decoration: const InputDecoration(labelText: 'Mode', isDense: true, border: OutlineInputBorder()),
                      items: [for (final e in tenderModes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      onChanged: (v) => setState(() => t.mode = v ?? 'cash'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: t.amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: amountFormat,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'Amount ₹', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  if (_tenders.length > 1)
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _tenders.remove(t)),
                    ),
                ]),
                if (t.mode != 'cash') ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: t.reference,
                        maxLength: 40,
                        decoration: InputDecoration(
                          labelText: t.mode == 'cheque' ? 'Cheque no.' : 'Reference (UTR)',
                          isDense: true,
                          counterText: '',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    if (t.mode == 'cheque') ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        icon: const Icon(Icons.event, size: 18),
                        label: Text(t.chequeDate ?? 'Cheque date'),
                        onPressed: () async {
                          final now = DateTime.now();
                          final d = await showDatePicker(
                            context: context,
                            initialDate: now,
                            firstDate: now.subtract(const Duration(days: 180)),
                            lastDate: now.add(const Duration(days: 180)),
                          );
                          if (d != null) setState(() => t.chequeDate = d.toIso8601String().substring(0, 10));
                        },
                      ),
                    ],
                  ]),
                ],
              ]),
            ),
          ),
        if (_tenders.length < 5)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _tenders.add(_TenderDraft()..mode = 'upi')),
              icon: const Icon(Icons.add),
              label: const Text('Split: add another mode'),
            ),
          ),
        TextField(
          controller: _notes,
          maxLength: 500,
          decoration: const InputDecoration(labelText: 'Notes (optional)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        Row(children: [
          const Text('Total', style: TextStyle(fontSize: 16)),
          const Spacer(),
          Text(_money(_total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          child: Text(_saving ? 'Saving…' : 'Save and print receipt'),
        ),
      ]),
    );
  }
}

// ── Statement ────────────────────────────────────────────────────────────────

class StatementScreen extends ConsumerStatefulWidget {
  final int shopId;
  final String shopName;
  const StatementScreen({super.key, required this.shopId, required this.shopName});

  @override
  ConsumerState<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends ConsumerState<StatementScreen> {
  late String _from = _fyStart();
  late String _to = _today();
  late Future<ShopStatement> _statement = _fetch();

  Future<ShopStatement> _fetch() => ref.read(invoiceProvider.notifier).statement(widget.shopId, from: _from, to: _to);
  void _reload() => setState(() => _statement = _fetch());

  Future<void> _pickRange() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: DateTime.parse(_from), end: DateTime.parse(_to)),
    );
    if (r == null) return;
    _from = r.start.toIso8601String().substring(0, 10);
    _to = r.end.toIso8601String().substring(0, 10);
    _reload();
  }

  Future<void> _openRow(StatementRow r) async {
    final screen = switch (r.kind) {
      'invoice' => InvoiceDetailScreen(invoiceId: r.id) as Widget,
      'receipt' => ReceiptDetailScreen(receiptId: r.id),
      _ => CreditNoteDetailScreen(cnId: r.id),
    };
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => screen));
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ShopStatement>(
      future: _statement,
      builder: (context, snap) {
        final s = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.shopName),
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            actions: [
              IconButton(tooltip: 'Dates', icon: const Icon(Icons.date_range), onPressed: _pickRange),
              if (s != null)
                IconButton(
                  tooltip: 'Print or share',
                  icon: const Icon(Icons.print),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PrintPreviewScreen(
                        title: 'Statement',
                        fileName: 'statement-${widget.shopId}-$_to.pdf',
                        build: (f, logo) => InvoicePdf.statement(s, ref.read(settingsProvider), f, logo: logo),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          body: snap.hasError
              ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))))
              : s == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () async => _reload(),
                      child: ListView(padding: const EdgeInsets.all(16), children: [
                        Text('${_d(_from)} to ${_d(_to)}', style: const TextStyle(color: Colors.black54)),
                        const SizedBox(height: 8),
                        _line('Opening balance', _bal(s.opening), bold: true),
                        const Divider(),
                        if (s.rows.isEmpty)
                          const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No entries in these dates'))),
                        for (final r in s.rows)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            onTap: () => _openRow(r),
                            title: Text('${r.no} · ${_d(r.date)}'),
                            subtitle: Text(switch (r.kind) { 'invoice' => 'Invoice', 'receipt' => 'Payment', _ => 'Credit note' }),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(r.debit > 0 ? '+ ${_money(r.debit)}' : '− ${_money(r.credit)}',
                                    style: TextStyle(fontWeight: FontWeight.w600, color: r.debit > 0 ? null : _kGreen)),
                                Text(_bal(r.balance), style: const TextStyle(fontSize: 11, color: Colors.black54)),
                              ],
                            ),
                          ),
                        const Divider(),
                        _line('Closing balance', _bal(s.closing), bold: true),
                        if (_to != _today()) _line('Balance today', _bal(s.balance)),
                      ]),
                    ),
        );
      },
    );
  }

  Widget _line(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(k, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ]),
      );
}

// ── Receipt and credit note details ─────────────────────────────────────────

class ReceiptDetailScreen extends ConsumerStatefulWidget {
  final int receiptId;
  const ReceiptDetailScreen({super.key, required this.receiptId});

  @override
  ConsumerState<ReceiptDetailScreen> createState() => _ReceiptDetailScreenState();
}

class _ReceiptDetailScreenState extends ConsumerState<ReceiptDetailScreen> {
  late final Future<Receipt> _receipt = ref.read(invoiceProvider.notifier).receipt(widget.receiptId);

  Future<void> _cancel(Receipt r) async {
    final reason = await _askReason(context, 'Cancel ${r.receiptNo}?', 'bounced, for a cheque that came back');
    if (reason == null) return;
    try {
      await ref.read(invoiceProvider.notifier).cancelReceipt(r.receiptId, reason);
      if (!mounted) return;
      _snack(context, 'Receipt cancelled');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Receipt>(
        future: _receipt,
        builder: (context, snap) {
          final r = snap.data;
          return Scaffold(
            appBar: AppBar(
              title: Text(r?.receiptNo ?? 'Receipt'),
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              actions: [
                if (r != null) IconButton(icon: const Icon(Icons.print), onPressed: () => _printReceipt(context, ref, r)),
                if (r != null && _office(ref) && !r.isCancelled)
                  IconButton(tooltip: 'Cancel receipt', icon: const Icon(Icons.cancel_outlined), onPressed: () => _cancel(r)),
              ],
            ),
            body: snap.hasError
                ? Center(child: Text(errorMessage(snap.error!)))
                : r == null
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(padding: const EdgeInsets.all(16), children: [
                        if (r.isCancelled)
                          Text('Cancelled${r.cancelReason != null ? ': ${r.cancelReason}' : ''}',
                              style: const TextStyle(color: _kRed, fontWeight: FontWeight.w600)),
                        ListTile(title: Text(r.shopName ?? ''), subtitle: Text('${_d(r.receiptDate)}${r.empName != null ? ' · ${r.empName}' : ''}')),
                        for (final t in r.tenders)
                          ListTile(
                            dense: true,
                            title: Text(tenderModes[t.mode] ?? t.mode),
                            subtitle: t.reference == null ? null : Text('${t.reference}${t.chequeDate != null ? ' · ${_d(t.chequeDate!)}' : ''}'),
                            trailing: Text(_money(t.amount)),
                          ),
                        const Divider(),
                        ListTile(
                          title: const Text('Total', style: TextStyle(fontWeight: FontWeight.w700)),
                          trailing: Text(_money(r.total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                        if (r.notes != null) Padding(padding: const EdgeInsets.all(16), child: Text(r.notes!)),
                      ]),
          );
        },
      );
}

class CreditNoteDetailScreen extends ConsumerStatefulWidget {
  final int cnId;
  const CreditNoteDetailScreen({super.key, required this.cnId});

  @override
  ConsumerState<CreditNoteDetailScreen> createState() => _CreditNoteDetailScreenState();
}

class _CreditNoteDetailScreenState extends ConsumerState<CreditNoteDetailScreen> {
  late final Future<CreditNote> _cn = ref.read(invoiceProvider.notifier).creditNote(widget.cnId);

  Future<void> _cancel(CreditNote cn) async {
    final reason = await _askReason(context, 'Cancel ${cn.cnNo}?', 'the goods were not returned');
    if (reason == null) return;
    try {
      await ref.read(invoiceProvider.notifier).cancelCreditNote(cn.cnId, reason);
      if (!mounted) return;
      _snack(context, 'Credit note cancelled');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CreditNote>(
        future: _cn,
        builder: (context, snap) {
          final cn = snap.data;
          return Scaffold(
            appBar: AppBar(
              title: Text(cn?.cnNo ?? 'Credit note'),
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              actions: [
                if (cn != null) IconButton(icon: const Icon(Icons.print), onPressed: () => _printCreditNote(context, ref, cn)),
                if (cn != null && _office(ref) && !cn.isCancelled)
                  IconButton(tooltip: 'Cancel credit note', icon: const Icon(Icons.cancel_outlined), onPressed: () => _cancel(cn)),
              ],
            ),
            body: snap.hasError
                ? Center(child: Text(errorMessage(snap.error!)))
                : cn == null
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(padding: const EdgeInsets.all(16), children: [
                        if (cn.isCancelled)
                          Text('Cancelled${cn.cancelReason != null ? ': ${cn.cancelReason}' : ''}',
                              style: const TextStyle(color: _kRed, fontWeight: FontWeight.w600)),
                        ListTile(
                          title: Text(cn.shopName ?? ''),
                          subtitle: Text('${_d(cn.cnDate)} · against ${cn.invoiceNo ?? ''}\n'
                              '${returnReasons[cn.reason] ?? cn.reason} · '
                              '${cn.settleMode == 'refund' ? 'refunded (${tenderModes[cn.refundMode] ?? ''})' : 'adjusted against the balance'}'),
                        ),
                        for (final i in cn.items)
                          ListTile(
                            dense: true,
                            title: Text(i.productName ?? ''),
                            subtitle: Text('${i.quantityLabel}${i.restock ? ' · back to stock' : ''}'),
                            trailing: Text(_money(i.totalPrice)),
                          ),
                        const Divider(),
                        ListTile(
                          title: const Text('Total', style: TextStyle(fontWeight: FontWeight.w700)),
                          trailing: Text(_money(cn.total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                      ]),
          );
        },
      );
}

// ── Return goods ─────────────────────────────────────────────────────────────

class _ReturnLine {
  final InvoiceItem item;
  final int returnedUnits;
  final int returnedTaxable; // paise
  final int returnedTax; // paise
  final boxes = TextEditingController();
  final pieces = TextEditingController();
  bool restock = true;
  _ReturnLine(this.item, this.returnedUnits, this.returnedTaxable, this.returnedTax);

  int get qpb => item.qtyPerBox ?? 0;
  int get allUnits => unitsOf(item.quantity, item.looseQty, item.qtyPerBox);
  int get left => allUnits - returnedUnits;
  int get quantity => int.tryParse(boxes.text.trim()) ?? 0;
  int get loose => qpb > 0 ? int.tryParse(pieces.text.trim()) ?? 0 : 0;
  int get units => unitsOf(quantity, loose, item.qtyPerBox);

  /// This return's share in paise, as the server will compute it.
  (int, int) get share => returnedShare(
        lineUnits: allUnits,
        lineTaxable: toPaise(item.taxableAmount),
        lineTax: toPaise(item.taxAmount),
        returnedUnits: returnedUnits,
        returnedTaxable: returnedTaxable,
        returnedTax: returnedTax,
        units: units,
      );
}

/// Goods back from a shop against one of its invoices, at that invoice's own
/// rates. Needs the server (to know what was invoiced and already returned).
class ReturnGoodsScreen extends ConsumerStatefulWidget {
  final ShopDetails shop;
  const ReturnGoodsScreen({super.key, required this.shop});

  @override
  ConsumerState<ReturnGoodsScreen> createState() => _ReturnGoodsScreenState();
}

class _ReturnGoodsScreenState extends ConsumerState<ReturnGoodsScreen> {
  late final Future<List<Invoice>> _invoices =
      ref.read(invoiceUsecaseProvider).list({'shop_id': widget.shop.shopId, 'status': 'active'});
  Invoice? _invoice;
  List<_ReturnLine>? _lines;
  String _reason = 'unsold';
  String _settle = 'adjust';
  String _refundMode = 'cash';
  bool _saving = false;

  Future<void> _pick(Invoice summary) async {
    setState(() => _invoice = summary);
    try {
      final vm = ref.read(invoiceProvider.notifier);
      final inv = await vm.get(summary.invoiceId);
      // What active credit notes already returned, per invoice line.
      final units = <int, int>{}, taxable = <int, int>{}, tax = <int, int>{};
      for (final c in await vm.creditNotes({'invoice_id': inv.invoiceId, 'status': 'active'})) {
        for (final i in (await vm.creditNote(c.cnId)).items) {
          units[i.invoiceItemId] = (units[i.invoiceItemId] ?? 0) + unitsOf(i.quantity, i.looseQty, i.qtyPerBox);
          taxable[i.invoiceItemId] = (taxable[i.invoiceItemId] ?? 0) + toPaise(i.taxableAmount);
          tax[i.invoiceItemId] = (tax[i.invoiceItemId] ?? 0) + toPaise(i.taxAmount);
        }
      }
      if (!mounted) return;
      setState(() {
        _invoice = inv;
        _lines = [
          for (final i in inv.items)
            if (i.invoiceItemId != null)
              _ReturnLine(i, units[i.invoiceItemId] ?? 0, taxable[i.invoiceItemId] ?? 0, tax[i.invoiceItemId] ?? 0),
        ];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _invoice = null);
      _snack(context, errorMessage(e), error: true);
    }
  }

  ({int taxable, int cgst, int sgst, int igst}) get _totals {
    final lines = [for (final l in _lines ?? <_ReturnLine>[]) if (l.units > 0) l];
    final rows = splitTax([for (final l in lines) TaxRow('', l.item.taxRate, l.share.$2)], _invoice?.isInterstate ?? false);
    int sum(int Function(TaxRow) f) => rows.fold(0, (a, r) => a + f(r));
    return (taxable: lines.fold(0, (a, l) => a + l.share.$1), cgst: sum((r) => r.cgst), sgst: sum((r) => r.sgst), igst: sum((r) => r.igst));
  }

  Future<void> _save() async {
    final inv = _invoice!;
    final chosen = [for (final l in _lines!) if (l.units > 0) l];
    if (chosen.isEmpty) return _snack(context, 'Enter what came back.', error: true);
    for (final l in chosen) {
      if (l.qpb > 0 && l.loose >= l.qpb) return _snack(context, '${l.item.productName}: pieces must be fewer than a box', error: true);
      if (l.units > l.left) return _snack(context, '${l.item.productName}: only ${l.left} left to return', error: true);
    }
    final body = <String, dynamic>{
      'invoice_id': inv.invoiceId,
      'reason': _reason,
      'settle_mode': _settle,
      if (_settle == 'refund') 'refund_mode': _refundMode,
      'lines': [
        for (final l in chosen)
          {'invoice_item_id': l.item.invoiceItemId, 'quantity': l.quantity, 'loose_qty': l.loose, 'restock': l.restock},
      ],
    };
    setState(() => _saving = true);
    final vm = ref.read(invoiceProvider.notifier);
    try {
      CreditNote? cn;
      if (_office(ref)) {
        cn = await vm.creditNote(await vm.createCreditNote(body));
      } else {
        final no = await vm.takeNextNumber('credit_note');
        body.addAll({'client_cn_id': const Uuid().v4(), 'cn_no': no, 'cn_date': _today()});
        try {
          cn = await vm.creditNote(await vm.createCreditNote(body));
        } catch (e) {
          if (toAppException(e) is! NetworkException) rethrow;
          // The connection dropped: queue it (same id and number) and print the phone's figures.
          final t = _totals;
          await vm.queueVanSale(QueuedInvoice(
            kind: 'credit_note',
            localId: body['client_cn_id'] as String,
            invoiceNo: no,
            shopName: widget.shop.shopName,
            invoiceDate: _today(),
            total: toRupees(t.taxable + t.cgst + t.sgst + t.igst),
            payload: body,
            status: 'pending',
          ));
          cn = CreditNote(
            cnId: 0,
            cnNo: no,
            cnDate: _today(),
            invoiceId: inv.invoiceId,
            invoiceNo: inv.invoiceNo,
            invoiceDate: inv.invoiceDate,
            gstApplied: inv.gstApplied,
            isInterstate: inv.isInterstate,
            shopId: inv.shopId,
            shopName: inv.buyerName ?? inv.shopName,
            buyerAddress: inv.buyerAddress,
            buyerGstin: inv.buyerGstin,
            reason: _reason,
            settleMode: _settle,
            refundMode: _settle == 'refund' ? _refundMode : null,
            taxableAmount: toRupees(t.taxable),
            cgst: toRupees(t.cgst),
            sgst: toRupees(t.sgst),
            igst: toRupees(t.igst),
            total: toRupees(t.taxable + t.cgst + t.sgst + t.igst),
            items: [
              for (final l in chosen)
                CreditNoteItem(
                  invoiceItemId: l.item.invoiceItemId!,
                  productName: l.item.productName,
                  qtyPerBox: l.item.qtyPerBox,
                  taxRate: l.item.taxRate,
                  quantity: l.quantity,
                  looseQty: l.loose,
                  taxableAmount: toRupees(l.share.$1),
                  taxAmount: toRupees(l.share.$2),
                  totalPrice: toRupees(l.share.$1 + l.share.$2),
                  restock: l.restock,
                ),
            ],
          );
        }
      }
      if (!mounted) return;
      _snack(context, 'Credit note ${cn.cnNo} saved');
      await _printCreditNote(context, ref, cn);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, e is StateError ? e.message : errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_invoice == null ? 'Return goods: pick the invoice' : 'Return against ${_invoice!.invoiceNo}'),
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
      ),
      body: _invoice == null ? _invoicePicker() : (_lines == null ? const Center(child: CircularProgressIndicator()) : _form()),
    );
  }

  Widget _invoicePicker() => FutureBuilder<List<Invoice>>(
        future: _invoices,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) return const Center(child: Text('This shop has no invoices'));
          return ListView(children: [
            for (final i in list)
              ListTile(
                title: Text(i.invoiceNo, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(_d(i.invoiceDate)),
                trailing: Text(_money(i.total)),
                onTap: () => _pick(i),
              ),
          ]);
        },
      );

  Widget _form() {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final t = _totals;
    return ListView(padding: const EdgeInsets.all(16), children: [
      for (final l in _lines!)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.item.productName ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('Invoiced ${l.item.quantityLabel}${l.returnedUnits > 0 ? ' · ${l.returnedUnits} pcs already returned' : ''}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
              if (l.left == 0)
                const Text('All returned', style: TextStyle(color: Colors.black45))
              else ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: l.boxes,
                      keyboardType: TextInputType.number,
                      inputFormatters: digits,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                          labelText: l.qpb > 0 ? 'Boxes' : 'Quantity', isDense: true, border: const OutlineInputBorder()),
                    ),
                  ),
                  if (l.qpb > 0) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: l.pieces,
                        keyboardType: TextInputType.number,
                        inputFormatters: digits,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Pieces', isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ]),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: l.restock,
                  onChanged: (v) => setState(() => l.restock = v ?? false),
                  title: const Text('Back into stock (good condition)'),
                ),
                if (l.units > 0) Text('Credit ${_money(toRupees(l.share.$1 + l.share.$2))}', style: const TextStyle(color: _kGreen)),
              ],
            ]),
          ),
        ),
      DropdownButtonFormField<String>(
        value: _reason,
        decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
        items: [for (final e in returnReasons.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => setState(() {
          _reason = v ?? 'other';
          // Damaged or expired goods don't go back on the shelf.
          if (_reason == 'damaged' || _reason == 'expired') {
            for (final l in _lines!) {
              l.restock = false;
            }
          }
        }),
      ),
      const SizedBox(height: 12),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'adjust', label: Text('Adjust balance')),
          ButtonSegment(value: 'refund', label: Text('Refund money')),
        ],
        selected: {_settle},
        onSelectionChanged: (v) => setState(() => _settle = v.first),
      ),
      if (_settle == 'refund') ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _refundMode,
          decoration: const InputDecoration(labelText: 'Refunded by', border: OutlineInputBorder()),
          items: [for (final e in tenderModes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => _refundMode = v ?? 'cash'),
        ),
      ],
      const SizedBox(height: 12),
      Row(children: [
        const Text('Credit total', style: TextStyle(fontSize: 16)),
        const Spacer(),
        Text(_money(toRupees(t.taxable + t.cgst + t.sgst + t.igst)), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 16),
      ElevatedButton(
        onPressed: _saving ? null : _save,
        style: ElevatedButton.styleFrom(
          backgroundColor: _kOrange,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        child: Text(_saving ? 'Saving…' : 'Save and print credit note'),
      ),
    ]);
  }
}

// ── Admin: outstanding ───────────────────────────────────────────────────────

/// Shops that owe money, oldest due first, with ageing; a reminder shares the
/// shop's statement (WhatsApp or any app).
class OutstandingScreen extends ConsumerStatefulWidget {
  const OutstandingScreen({super.key});

  @override
  ConsumerState<OutstandingScreen> createState() => _OutstandingScreenState();
}

class _OutstandingScreenState extends ConsumerState<OutstandingScreen> {
  int? _employeeId;
  String? _region;
  late Future<List<OutstandingShop>> _rows = _fetch();

  Future<List<OutstandingShop>> _fetch() =>
      ref.read(invoiceProvider.notifier).outstanding({if (_employeeId != null) 'employee_id': _employeeId});

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref
        .read(employeeloginViewModelProvider.notifier)
        .getEmployeeList(ref.read(adminloginViewModelProvider).companyId ?? ''));
  }

  Future<void> _remind(OutstandingShop o) async {
    try {
      final settings = ref.read(settingsProvider);
      final s = await ref.read(invoiceProvider.notifier).statement(o.shopId, from: _fyStart(), to: _today());
      final pdf = await InvoicePdf.statement(s, settings, PdfPageFormat.a4);
      await SharePlus.instance.share(ShareParams(
        text: 'Dear ${o.shopName ?? 'customer'}, your balance with ${settings.companyName ?? 'us'} is '
            'Rs.${o.balance.toStringAsFixed(2)}${o.oldestDue != null ? ', due since ${_d(o.oldestDue!)}' : ''}. '
            'The statement is attached. Thank you.',
        files: [XFile.fromData(pdf, name: 'statement-${o.shopId}.pdf', mimeType: 'application/pdf')],
      ));
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final employees = ref.watch(employeeloginViewModelProvider).employeeList.valueOrNull ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Outstanding'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: FutureBuilder<List<OutstandingShop>>(
        future: _rows,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))));
          final all = snap.data;
          if (all == null) return const Center(child: CircularProgressIndicator());
          final regions = {for (final o in all) if (o.regionName != null) o.regionName!}.toList()..sort();
          final rows = [for (final o in all) if (_region == null || o.regionName == _region) o];
          final total = rows.fold<double>(0, (s, o) => s + o.balance);
          return RefreshIndicator(
            onRefresh: () async => setState(() => _rows = _fetch()),
            child: ListView(padding: const EdgeInsets.all(12), children: [
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    value: _region,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Region', isDense: true, border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('All')),
                      for (final r in regions) DropdownMenuItem<String?>(value: r, child: Text(r)),
                    ],
                    onChanged: (v) => setState(() => _region = v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    value: _employeeId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'SO', isDense: true, border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('All')),
                      for (final e in employees)
                        if (e.empId != null && e.roleId == 2) DropdownMenuItem<int?>(value: e.empId, child: Text(e.empName ?? '')),
                    ],
                    onChanged: (v) => setState(() {
                      _employeeId = v;
                      _rows = _fetch();
                    }),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Text('${rows.length} shops · ${_bal(total)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              if (rows.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Nothing outstanding'))),
              for (final o in rows)
                Card(
                  child: InkWell(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => StatementScreen(shopId: o.shopId, shopName: o.shopName ?? '')),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text(o.shopName ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          Text(_bal(o.balance),
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: o.creditLimit != null && o.balance > o.creditLimit! ? _kRed : null)),
                        ]),
                        Text('${o.regionName ?? ''}${o.oldestDue != null ? ' · due since ${_d(o.oldestDue!)}' : ''}',
                            style: const TextStyle(fontSize: 12, color: Colors.black54)),
                        if (o.buckets.length == 4) ...[
                          const SizedBox(height: 6),
                          Row(children: [
                            for (final (label, v) in [('0-30', o.buckets[0]), ('31-60', o.buckets[1]), ('61-90', o.buckets[2]), ('90+', o.buckets[3])])
                              Expanded(
                                child: Column(children: [
                                  Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
                                  Text(v == 0 ? '-' : v.toStringAsFixed(0),
                                      style: TextStyle(fontSize: 12, color: label == '90+' && v > 0 ? _kRed : null)),
                                ]),
                              ),
                            IconButton(tooltip: 'Send reminder', icon: const Icon(Icons.send_outlined), onPressed: () => _remind(o)),
                          ]),
                        ],
                      ]),
                    ),
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// SO home: today's collections by mode (the server's plus any still queued here).
class CollectedTodayCard extends ConsumerStatefulWidget {
  const CollectedTodayCard({super.key});

  @override
  ConsumerState<CollectedTodayCard> createState() => _CollectedTodayCardState();
}

class _CollectedTodayCardState extends ConsumerState<CollectedTodayCard> {
  late final Future<Map<String, double>> _byMode = _load();

  Future<Map<String, double>> _load() async {
    final vm = ref.read(invoiceProvider.notifier);
    final today = _today();
    final out = <String, double>{};
    void add(String mode, double amount) => out[mode] = (out[mode] ?? 0) + amount;
    try {
      for (final r in await vm.receipts({'from': today, 'to': today, 'status': 'active'})) {
        for (final t in r.tenders) {
          add(t.mode, t.amount);
        }
      }
    } catch (_) {
      // Offline: only what this phone still holds.
    }
    for (final q in await vm.vanSales('pending')) {
      if (q.kind != 'receipt' || q.invoiceDate != today) continue;
      for (final t in (q.payload['tenders'] as List).cast<Map>()) {
        add(t['mode'] as String, (t['amount'] as num).toDouble());
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(settingsProvider).invoicingEnabled) return const SizedBox.shrink();
    return FutureBuilder<Map<String, double>>(
      future: _byMode,
      builder: (_, snap) {
        final m = snap.data ?? const {};
        final total = m.values.fold<double>(0, (a, b) => a + b);
        return Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.payments_outlined, color: _kOrange),
                const SizedBox(width: 8),
                const Text('Collected today', style: TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                Text(_money(total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ]),
              if (m.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 12, children: [
                  for (final e in m.entries) Text('${tenderModes[e.key] ?? e.key} ${_money(e.value)}', style: const TextStyle(fontSize: 12)),
                ]),
              ],
            ]),
          ),
        );
      },
    );
  }
}
