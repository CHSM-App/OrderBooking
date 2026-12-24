import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/screens/print_preview_screen.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';

const _kOrange = Color(0xFFE8720C);
const _kRed = Color(0xFFDC2626);

String _money(double v) => '₹${v.toStringAsFixed(2)}';

/// Print preview for an invoice; the first print or share is recorded. A van
/// sale not yet synced (invoiceId 0) prints from the phone's own figures.
Future<void> openInvoicePrint(BuildContext context, WidgetRef ref, Invoice inv) {
  final settings = ref.read(settingsProvider);
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PrintPreviewScreen(
        title: inv.invoiceNo,
        fileName: '${inv.invoiceNo.replaceAll('/', '-')}.pdf',
        build: (format, logo) => InvoicePdf.invoice(inv, settings, format, logo: logo),
        onPrinted: inv.invoiceId == 0 || inv.printedAt != null
            ? null
            : () => ref.read(invoiceProvider.notifier).markPrinted(inv.invoiceId).catchError((_) {}),
        shareLink: inv.receiptToken == null ? null : '${baseUrl}i/${inv.receiptToken}',
      ),
    ),
  );
}
String _date(String iso) => iso.length >= 10 ? iso.substring(0, 10) : iso;

/// Invoices (FEATURE_PLAN Phase 2). The admin sees every invoice; an SO their own.
class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key});

  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  bool _showCancelled = false;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() => ref.read(invoiceProvider.notifier).load({'status': _showCancelled ? 'cancelled' : 'active'});

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(invoiceProvider).list;
    final q = _search.text.trim().toLowerCase();
    return Scaffold(
      appBar: AppBar(title: const Text('Invoices'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Number or shop',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('Cancelled'),
              selected: _showCancelled,
              onSelected: (v) {
                setState(() => _showCancelled = v);
                _load();
              },
            ),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ListView(children: [
                Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(e), textAlign: TextAlign.center)),
              ]),
              data: (all) {
                final rows = all.where((i) =>
                    q.isEmpty || i.invoiceNo.toLowerCase().contains(q) || (i.shopName ?? '').toLowerCase().contains(q)).toList();
                if (rows.isEmpty) {
                  return ListView(children: const [
                    Padding(padding: EdgeInsets.all(32), child: Text('No invoices', textAlign: TextAlign.center)),
                  ]);
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final inv = rows[i];
                    return Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        title: Text(inv.invoiceNo, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${inv.shopName ?? ''} · ${_date(inv.invoiceDate)}'
                            '${inv.empName != null ? ' · ${inv.empName}' : ''}'),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(_money(inv.total), style: const TextStyle(fontWeight: FontWeight.w700)),
                            if (inv.clientTotal != null)
                              const Text('Total differs', style: TextStyle(fontSize: 11, color: _kRed)),
                          ],
                        ),
                        onTap: () => Navigator.push<bool>(
                          context,
                          MaterialPageRoute(builder: (_) => InvoiceDetailScreen(invoiceId: inv.invoiceId)),
                        ).then((changed) {
                          if (changed == true) _load();
                        }),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ]),
    );
  }
}

/// One invoice: lines, GST, totals; the admin can cancel it (the number stays used).
class InvoiceDetailScreen extends ConsumerStatefulWidget {
  final int invoiceId;
  const InvoiceDetailScreen({super.key, required this.invoiceId});

  @override
  ConsumerState<InvoiceDetailScreen> createState() => _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends ConsumerState<InvoiceDetailScreen> {
  late Future<Invoice> _invoice = ref.read(invoiceProvider.notifier).get(widget.invoiceId);

  bool get _isAdmin {
    final t = ref.read(tokenProvider);
    return t.roleId == 1 && !t.fieldMode;
  }

  Future<void> _cancel(Invoice inv) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancel ${inv.invoiceNo}?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('The number stays used. The order can be invoiced again.'),
          const SizedBox(height: 12),
          TextField(
            controller: reason,
            maxLength: 200,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(
            onPressed: () => reason.text.trim().isEmpty ? null : Navigator.pop(c, true),
            child: const Text('Cancel invoice', style: TextStyle(color: _kRed)),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (ok != true || text.isEmpty) return;
    try {
      await ref.read(invoiceProvider.notifier).cancel(inv.invoiceId, text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invoice cancelled'), backgroundColor: Colors.green));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: _kRed));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Invoice>(
      future: _invoice,
      builder: (context, snap) {
        final inv = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: Text(inv?.invoiceNo ?? 'Invoice'),
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            actions: [
              if (inv != null)
                IconButton(tooltip: 'Print or share', icon: const Icon(Icons.print), onPressed: () => openInvoicePrint(context, ref, inv)),
              if (inv != null && _isAdmin && !inv.isCancelled)
                IconButton(tooltip: 'Cancel invoice', icon: const Icon(Icons.cancel_outlined), onPressed: () => _cancel(inv)),
            ],
          ),
          body: snap.hasError
              ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))))
              : inv == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () async => setState(() => _invoice = ref.read(invoiceProvider.notifier).get(widget.invoiceId)),
                      child: _body(inv),
                    ),
        );
      },
    );
  }

  Widget _row(String label, String value, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(color: bold ? null : Colors.black54))),
          Text(value, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color)),
        ]),
      );

  Widget _body(Invoice inv) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (inv.isCancelled)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(10)),
          child: Text('Cancelled${inv.cancelReason != null ? ': ${inv.cancelReason}' : ''}',
              style: const TextStyle(color: _kRed, fontWeight: FontWeight.w600)),
        ),
      if (inv.clientTotal != null)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(10)),
          child: Text('The phone printed ${_money(inv.clientTotal!)}; the server totals it at ${_money(inv.total)} '
              'and keeps its own figure.'),
        ),
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(inv.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            _row('Date', _date(inv.invoiceDate)),
            _row('Bill to', inv.buyerName ?? inv.shopName ?? ''),
            if (inv.buyerGstin != null) _row('GSTIN', inv.buyerGstin!),
            _row('Type', inv.supplyType),
            if (inv.gstApplied) _row('Supply', inv.isInterstate ? 'Interstate (IGST)' : 'Within state (CGST + SGST)'),
            if (inv.empName != null) _row('Salesperson', inv.empName!),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      for (final it in inv.items)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${it.productName ?? ''}${it.unitLabel.isEmpty ? '' : ' · ${it.unitLabel}'}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              _row('${it.quantityLabel} × ${_money(it.price)}', _money(it.totalPrice), bold: true),
              if (it.discountAmount > 0) _row('Discount', '− ${_money(it.discountAmount)}'),
              if (it.taxAmount > 0)
                _row('GST ${it.taxRate?.toStringAsFixed(it.taxRate! % 1 == 0 ? 0 : 2)}%${it.hsnCode != null ? ' · HSN ${it.hsnCode}' : ''}',
                    _money(it.taxAmount)),
            ]),
          ),
        ),
      for (final c in inv.charges) _row(c.name, _money(c.amount + c.tax)),
      const Divider(),
      if (inv.subtotal != null) _row('Subtotal', _money(inv.subtotal!)),
      if ((inv.discountAmount ?? 0) > 0) _row('Discount', '− ${_money(inv.discountAmount!)}'),
      _row('Taxable', _money(inv.taxableAmount)),
      if (inv.cgst > 0) _row('CGST', _money(inv.cgst)),
      if (inv.sgst > 0) _row('SGST', _money(inv.sgst)),
      if (inv.igst > 0) _row('IGST', _money(inv.igst)),
      if ((inv.roundOff ?? 0) != 0) _row('Round off', _money(inv.roundOff!)),
      _row('Total', _money(inv.total), bold: true, color: _kOrange),
    ]);
  }
}

/// Documents from this phone (van sales, payments, returns) that the server
/// refused (duplicate number, van sales off...). Retry once the admin has fixed the cause, or discard.
class VanSalesAttentionScreen extends ConsumerStatefulWidget {
  const VanSalesAttentionScreen({super.key});

  @override
  ConsumerState<VanSalesAttentionScreen> createState() => _VanSalesAttentionScreenState();
}

class _VanSalesAttentionScreenState extends ConsumerState<VanSalesAttentionScreen> {
  late Future<List<QueuedInvoice>> _rows = ref.read(invoiceProvider.notifier).vanSales('attention');

  Future<void> _resolve(QueuedInvoice q, {required bool retry}) async {
    if (!retry) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Discard ${q.invoiceNo}?'),
          content: const Text('It is removed from this phone. Tell your admin about the printed copy.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard', style: TextStyle(color: _kRed))),
          ],
        ),
      );
      if (ok != true) return;
    }
    await ref.read(invoiceProvider.notifier).resolveVanSale(q.localId, retry: retry);
    if (mounted) setState(() => _rows = ref.read(invoiceProvider.notifier).vanSales('attention'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Needs attention'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: FutureBuilder<List<QueuedInvoice>>(
        future: _rows,
        builder: (_, snap) {
          final rows = snap.data;
          if (rows == null) return const Center(child: CircularProgressIndicator());
          if (rows.isEmpty) return const Center(child: Text('Nothing needs attention'));
          return ListView(padding: const EdgeInsets.all(16), children: [
            for (final q in rows)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${const {'receipt': 'Payment', 'credit_note': 'Credit note'}[q.kind] ?? 'Invoice'} ${q.invoiceNo} · ${_money(q.total)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${q.shopName ?? ''} · ${q.invoiceDate}', style: const TextStyle(color: Colors.black54)),
                    const SizedBox(height: 6),
                    Text(q.error ?? '', style: const TextStyle(color: _kRed)),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      TextButton(onPressed: () => _resolve(q, retry: false), child: const Text('Discard')),
                      TextButton(onPressed: () => _resolve(q, retry: true), child: const Text('Retry')),
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
