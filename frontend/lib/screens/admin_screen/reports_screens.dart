import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/stock_screens.dart';
import 'package:order_booking_app/services/excel_export.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

// Reports, GST returns, the audit log and expense approvals (FEATURE_PLAN
// Phase 6). Admin, online.

const _kOrange = Color(0xFFE8720C);
const _kRed = Color(0xFFDC2626);
const _kGreen = Color(0xFF16A34A);

String _money(num? v) => '₹${(v ?? 0).toStringAsFixed(2)}';
num _n(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;
String _today() => nowIst().toIso8601String().substring(0, 10);
String _monthStart() => '${_today().substring(0, 8)}01';

void _snack(BuildContext context, String text, {bool error = false}) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? _kRed : _kGreen));

AppBar _bar(String title, {List<Widget>? actions, PreferredSizeWidget? bottom}) =>
    AppBar(title: Text(title), backgroundColor: _kOrange, foregroundColor: Colors.white, actions: actions, bottom: bottom);

Future<DateTimeRange?> _pickRange(BuildContext context, String from, String to) => showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: DateTime.parse(from), end: DateTime.parse(to)),
    );

String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);

// ── Admin home: today ────────────────────────────────────────────────────────

/// Today's billing figures for the admin home, when invoicing or stock is on.
class TodayCard extends ConsumerStatefulWidget {
  const TodayCard({super.key});

  @override
  ConsumerState<TodayCard> createState() => _TodayCardState();
}

class _TodayCardState extends ConsumerState<TodayCard> {
  late final Future<Map<String, dynamic>> _data = ref.read(reportsRepositoryProvider).dashboard();

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    if (!s.invoicingEnabled && !s.inventoryEnabled) return const SizedBox.shrink();
    return FutureBuilder<Map<String, dynamic>>(
      future: _data,
      builder: (_, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        Widget tile(String label, String value, {Color? color, VoidCallback? onTap}) => Expanded(
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color)),
                  ]),
                ),
              ),
            );
        return Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.fromLTRB(8, 4, 8, 0), child: Text('Today', style: TextStyle(fontWeight: FontWeight.w700))),
              Row(children: [
                tile('Orders', '${d['orders']} · ${_money(_n(d['orders_value']))}'),
                if (s.invoicingEnabled) tile('Invoiced', '${d['invoices']} · ${_money(_n(d['invoices_value']))}'),
              ]),
              if (s.invoicingEnabled)
                Row(children: [
                  tile('Collected', _money(_n(d['collected'])), color: _kGreen),
                  tile('Outstanding', _money(_n(d['outstanding']))),
                ]),
              if (s.inventoryEnabled)
                Row(children: [
                  tile('Low stock', '${d['low_stock']}', color: _n(d['low_stock']) > 0 ? Colors.orange : null,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StockScreen()))),
                  tile('Below zero', '${d['negative_stock']}', color: _n(d['negative_stock']) > 0 ? _kRed : null,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StockScreen()))),
                ]),
            ]),
          ),
        );
      },
    );
  }
}

// ── Reports ──────────────────────────────────────────────────────────────────

const _groups = {'day': 'Day', 'month': 'Month', 'region': 'Region', 'employee': 'SO', 'shop': 'Shop', 'product': 'Product'};

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 3, vsync: this)..addListener(() => setState(() {}));
  String _from = _monthStart();
  String _to = _today();
  String _by = 'day';
  Future<Map<String, dynamic>>? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _load() {
    final repo = ref.read(reportsRepositoryProvider);
    setState(() {
      _data = switch (_tabs.index) {
        0 => repo.sales(_by, _from, _to),
        1 => repo.collections(_from, _to),
        _ => repo.profit(_from, _to),
      };
    });
  }

  Future<void> _export(Map<String, dynamic> d) async {
    final rows = d['rows'] as List;
    final (name, table) = switch (_tabs.index) {
      0 => ('Sales by ${_groups[_by]}', tableOf(rows, {'label': _groups[_by]!, 'docs': _by == 'product' ? 'Pieces' : 'Documents', 'taxable': 'Taxable', 'tax': 'Tax', 'total': 'Total'})),
      1 => ('Collections', tableOf(rows, {'emp_name': 'Collected by', 'mode': 'Mode', 'receipts': 'Receipts', 'amount': 'Amount'})),
      _ => ('Profit', tableOf(rows, {'product_name': 'Product', 'pieces': 'Pieces', 'sales': 'Sales ex-GST', 'cost': 'Cost', 'profit': 'Profit', 'margin_pct': 'Margin %', 'cost_missing': 'Sales without cost'})),
    };
    try {
      await shareExcel('${name.replaceAll(' ', '_')}_${_from}_$_to.xlsx', {name: table});
    } catch (e) {
      if (mounted) _snack(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profitOk = ref.watch(settingsProvider).invoicingEnabled;
    return Scaffold(
      appBar: _bar('Reports',
          actions: [
            IconButton(
              icon: const Icon(Icons.date_range),
              onPressed: () async {
                final r = await _pickRange(context, _from, _to);
                if (r == null) return;
                _from = _ymd(r.start);
                _to = _ymd(r.end);
                _load();
              },
            ),
          ],
          bottom: TabBar(
            controller: _tabs,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            onTap: (_) => _load(),
            tabs: const [Tab(text: 'Sales'), Tab(text: 'Collections'), Tab(text: 'Profit')],
          )),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))));
          final d = snap.data;
          if (d == null) return const Center(child: CircularProgressIndicator());
          final rows = d['rows'] as List;
          return ListView(padding: const EdgeInsets.all(12), children: [
            Row(children: [
              Expanded(child: Text('$_from to $_to', style: const TextStyle(color: Colors.black54))),
              TextButton.icon(onPressed: () => _export(d), icon: const Icon(Icons.table_view), label: const Text('Excel')),
            ]),
            if (_tabs.index == 0) ...[
              Wrap(spacing: 6, children: [
                for (final e in _groups.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _by == e.key,
                    onSelected: (_) {
                      _by = e.key;
                      _load();
                    },
                  ),
              ]),
              Text('From ${d['source']}', style: const TextStyle(fontSize: 12, color: Colors.black45)),
              for (final r in rows)
                ListTile(
                  dense: true,
                  title: Text('${r['label'] ?? '—'}'),
                  subtitle: Text('${_by == 'product' ? '${r['docs']} pcs' : '${r['docs']} docs'} · tax ${_money(_n(r['tax']))}'),
                  trailing: Text(_money(_n(r['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              const Divider(),
              ListTile(
                title: const Text('Total', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: Text(_money(_n((d['totals'] as Map)['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ] else if (_tabs.index == 1) ...[
              for (final r in rows)
                ListTile(
                  dense: true,
                  title: Text('${r['emp_name']} · ${r['mode']}'),
                  subtitle: Text('${r['receipts']} receipts'),
                  trailing: Text(_money(_n(r['amount'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              const Divider(),
              ListTile(
                title: const Text('Total', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: Text(_money(rows.fold<num>(0, (s, r) => s + _n(r['amount']))), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ] else ...[
              if (!profitOk) const Text('Profit needs invoicing on (costs are frozen on invoice lines).'),
              for (final r in rows)
                ListTile(
                  dense: true,
                  title: Text('${r['product_name'] ?? ''}'),
                  subtitle: Text('Sales ${_money(_n(r['sales']))} · cost ${_money(_n(r['cost']))}'
                      '${_n(r['cost_missing']) > 0 ? ' · ${_money(_n(r['cost_missing']))} without a cost' : ''}'),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(_money(_n(r['profit'])), style: TextStyle(fontWeight: FontWeight.w700, color: _n(r['profit']) < 0 ? _kRed : _kGreen)),
                    if (r['margin_pct'] != null) Text('${r['margin_pct']}%', style: const TextStyle(fontSize: 11)),
                  ]),
                ),
            ],
            if (rows.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Nothing in these dates'))),
          ]);
        },
      ),
    );
  }
}

// ── GST returns ──────────────────────────────────────────────────────────────

class GstScreen extends ConsumerStatefulWidget {
  const GstScreen({super.key});

  @override
  ConsumerState<GstScreen> createState() => _GstScreenState();
}

class _GstScreenState extends ConsumerState<GstScreen> {
  // Default: last month (the one being filed).
  late String _month = () {
    final t = nowIst();
    final m = DateTime(t.year, t.month - 1);
    return '${m.year}-${m.month.toString().padLeft(2, '0')}';
  }();
  late Future<Map<String, dynamic>> _pack = ref.read(reportsRepositoryProvider).gstPack(_month);

  void _shift(int months) {
    final d = DateTime.parse('$_month-01');
    final m = DateTime(d.year, d.month + months);
    setState(() {
      _month = '${m.year}-${m.month.toString().padLeft(2, '0')}';
      _pack = ref.read(reportsRepositoryProvider).gstPack(_month);
    });
  }

  Future<void> _excel(Map<String, dynamic> pack) async {
    final g = pack['gstr1'] as Map;
    const taxCols = {'rate': 'Rate', 'taxable_value': 'Taxable Value', 'igst': 'Integrated Tax', 'cgst': 'Central Tax', 'sgst': 'State/UT Tax', 'cess': 'Cess Amount'};
    final b3 = pack['gstr3b'] as Map;
    try {
      await shareExcel('GST_$_month.xlsx', {
        'b2b': tableOf(g['b2b'], {'gstin': 'GSTIN/UIN of Recipient', 'receiver_name': 'Receiver Name', 'invoice_number': 'Invoice Number', 'invoice_date': 'Invoice date', 'invoice_value': 'Invoice Value', 'pos': 'Place Of Supply', 'reverse_charge': 'Reverse Charge', 'invoice_type': 'Invoice Type', ...taxCols}),
        'b2cl': tableOf(g['b2cl'], {'invoice_number': 'Invoice Number', 'invoice_date': 'Invoice date', 'invoice_value': 'Invoice Value', 'pos': 'Place Of Supply', ...taxCols}),
        'b2cs': tableOf(g['b2cs'], {'type': 'Type', 'pos': 'Place Of Supply', ...taxCols}),
        'cdnr': tableOf(g['cdnr'], {'gstin': 'GSTIN/UIN of Recipient', 'receiver_name': 'Receiver Name', 'note_number': 'Note Number', 'note_date': 'Note Date', 'note_type': 'Note Type', 'pos': 'Place Of Supply', 'note_value': 'Note Value', ...taxCols}),
        'exemp': tableOf(g['exemp'], {'description': 'Description', 'nil': 'Nil Rated Supplies', 'exempted': 'Exempted', 'non_gst': 'Non-GST supplies'}),
        'hsn(b2b)': tableOf(g['hsn_b2b'], {'hsn': 'HSN', 'description': 'Description', 'uqc': 'UQC', 'quantity': 'Total Quantity', 'total_value': 'Total Value', ...taxCols}),
        'hsn(b2c)': tableOf(g['hsn_b2c'], {'hsn': 'HSN', 'description': 'Description', 'uqc': 'UQC', 'quantity': 'Total Quantity', 'total_value': 'Total Value', ...taxCols}),
        'docs': tableOf(g['docs'], {'nature': 'Nature of Document', 'from': 'Sr. No. From', 'to': 'Sr. No. To', 'total': 'Total Number', 'cancelled': 'Cancelled'}),
        'GSTR-3B': [
          ['Head', 'Payable', 'Net ITC', 'Net liability'],
          for (final s in b3['summary'] as List) [s['head'], s['payable'], s['net_itc'], s['net_liability']],
          [],
          ['Section', 'Title', 'Taxable', 'IGST', 'CGST', 'SGST'],
          for (final s in b3['sections'] as List)
            [s['key'], s['title'], (s['totals'] as Map)['taxable_value'], (s['totals'] as Map)['igst'], (s['totals'] as Map)['cgst'], (s['totals'] as Map)['sgst']],
        ],
        'issues': tableOf(pack['issues'], {'type': 'Type', 'ref': 'Document', 'message': 'Issue'}),
      });
    } catch (e) {
      if (mounted) _snack(context, '$e', error: true);
    }
  }

  Future<void> _portalJson(Map<String, dynamic> pack) async {
    final file = File(p.join((await getTemporaryDirectory()).path, 'GSTR1_$_month.json'));
    await file.writeAsString(jsonEncode(pack['portal_json']));
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/json')], subject: 'GSTR-1 $_month'));
  }

  Future<void> _reconcile2b() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json'], withData: true);
    final bytes = picked?.files.single.bytes;
    if (bytes == null) return;
    try {
      final portal = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final r = await ref.read(reportsRepositoryProvider).gstr2b(_month, portal);
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (_) => DraggableScrollableSheet(
          expand: false,
          builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(16), children: [
            const Text('GSTR-2B against your purchases', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            for (final (key, title, color) in [
              ('matched', 'Matched', _kGreen),
              ('mismatched', 'Tax differs', Colors.orange),
              ('missing_in_books', 'In 2B, not entered as a purchase', _kRed),
              ('missing_in_2b', 'Entered, not in 2B (no ITC yet)', _kRed),
            ]) ...[
              const SizedBox(height: 12),
              Text('$title (${(r[key] as List).length})', style: TextStyle(fontWeight: FontWeight.w700, color: color)),
              for (final x in r[key] as List)
                ListTile(
                  dense: true,
                  title: Text('${x['supplier'] ?? ''} · ${x['bill_no']}'),
                  subtitle: Text('${x['gstin']} · ${x['date'] ?? ''}'),
                  trailing: Text(x['portal_tax'] != null ? 'tax ${x['tax']} / 2B ${x['portal_tax']}' : 'tax ${x['tax']}'),
                ),
            ],
          ]),
        ),
      );
    } catch (e) {
      if (mounted) _snack(context, e is FormatException ? 'That is not a GSTR-2B JSON file.' : errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('GST returns'),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _pack,
        builder: (context, snap) {
          final pack = snap.data;
          return ListView(padding: const EdgeInsets.all(12), children: [
            Row(children: [
              IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
              Expanded(child: Center(child: Text(_month, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)))),
              IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => _shift(1)),
            ]),
            if (snap.hasError) Padding(padding: const EdgeInsets.all(24), child: Text(errorMessage(snap.error!)))
            else if (pack == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else ..._body(pack),
          ]);
        },
      ),
    );
  }

  List<Widget> _body(Map<String, dynamic> pack) {
    final g = pack['gstr1'] as Map;
    num taxable(List rows) => rows.fold<num>(0, (s, r) => s + _n(r['taxable_value']));
    Widget stat(String label, List rows) => ListTile(
          dense: true,
          title: Text(label),
          subtitle: Text('${rows.length} rows'),
          trailing: Text(_money(taxable(rows))),
        );
    final issues = pack['issues'] as List;
    return [
      Wrap(spacing: 8, children: [
        FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: _kOrange), onPressed: () => _excel(pack), icon: const Icon(Icons.table_view), label: const Text('Excel')),
        OutlinedButton.icon(onPressed: () => _portalJson(pack), icon: const Icon(Icons.data_object), label: const Text('GSTR-1 JSON')),
        OutlinedButton.icon(onPressed: _reconcile2b, icon: const Icon(Icons.compare_arrows), label: const Text('Match GSTR-2B')),
      ]),
      const SizedBox(height: 8),
      const Text('GSTR-1', style: TextStyle(fontWeight: FontWeight.w700)),
      stat('B2B invoices', g['b2b']),
      stat('B2C large (interstate, over ₹1 lakh)', g['b2cl']),
      stat('B2C small', g['b2cs']),
      stat('Credit notes (registered)', g['cdnr']),
      stat('HSN summary (B2B)', g['hsn_b2b']),
      stat('HSN summary (B2C)', g['hsn_b2c']),
      const SizedBox(height: 8),
      const Text('GSTR-3B', style: TextStyle(fontWeight: FontWeight.w700)),
      for (final s in (pack['gstr3b'] as Map)['summary'] as List)
        ListTile(
          dense: true,
          title: Text('${s['head']}'),
          subtitle: Text('Payable ${_money(_n(s['payable']))} · ITC ${_money(_n(s['net_itc']))}'),
          trailing: Text(_money(_n(s['net_liability'])), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      const SizedBox(height: 8),
      const Text('Checks', style: TextStyle(fontWeight: FontWeight.w700)),
      for (final c in pack['reconciliation'] as List)
        ListTile(
          dense: true,
          leading: Icon(c['result'] == 'PASS' ? Icons.check_circle : Icons.error, color: c['result'] == 'PASS' ? _kGreen : _kRed),
          title: Text('${c['check']}'),
          subtitle: c['result'] == 'PASS' ? null : Text('Differs by ${c['difference']}'),
        ),
      if (issues.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Fix before filing (${issues.length})', style: const TextStyle(fontWeight: FontWeight.w700, color: _kRed)),
        for (final i in issues) ListTile(dense: true, title: Text('${i['message']}'), subtitle: i['ref'] == null ? null : Text('${i['ref']}')),
      ],
    ];
  }
}

// ── Audit log ────────────────────────────────────────────────────────────────

const _entities = {
  '': 'All', 'invoice': 'Invoices', 'receipt': 'Payments', 'credit_note': 'Returns', 'order': 'Orders', 'stock': 'Stock',
  'purchase': 'Purchases', 'expense': 'Expenses', 'settings': 'Settings', 'employee': 'Employees', 'shop': 'Shops', 'auth': 'Sign-ins',
};

class AuditLogScreen extends ConsumerStatefulWidget {
  const AuditLogScreen({super.key});

  @override
  ConsumerState<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends ConsumerState<AuditLogScreen> {
  String _entity = '';
  String _from = _monthStart();
  String _to = _today();
  late Future<List<dynamic>> _rows = _fetch();

  Future<List<dynamic>> _fetch() => ref.read(reportsRepositoryProvider).audit(entity: _entity, from: _from, to: _to);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Audit log', actions: [
        IconButton(
          icon: const Icon(Icons.date_range),
          onPressed: () async {
            final r = await _pickRange(context, _from, _to);
            if (r == null) return;
            setState(() {
              _from = _ymd(r.start);
              _to = _ymd(r.end);
              _rows = _fetch();
            });
          },
        ),
      ]),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            for (final e in _entities.entries)
              Padding(
                padding: const EdgeInsets.all(4),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: _entity == e.key,
                  onSelected: (_) => setState(() {
                    _entity = e.key;
                    _rows = _fetch();
                  }),
                ),
              ),
          ]),
        ),
        Expanded(
          child: FutureBuilder<List<dynamic>>(
            future: _rows,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
              final rows = snap.data;
              if (rows == null) return const Center(child: CircularProgressIndicator());
              if (rows.isEmpty) return const Center(child: Text('Nothing logged in these dates'));
              return ListView(children: [
                for (final a in rows)
                  ExpansionTile(
                    title: Text('${a['event_type']}${a['label'] != null ? ' · ${a['label']}' : ''}'),
                    subtitle: Text('${a['actor_name'] ?? ''} · ${'${a['created_at']}'.replaceFirst('T', ' ').substring(0, 16)} UTC'),
                    children: [
                      if (a['old_values'] != null) ListTile(dense: true, title: const Text('Before'), subtitle: Text('${a['old_values']}')),
                      if (a['new_values'] != null) ListTile(dense: true, title: const Text('After'), subtitle: Text('${a['new_values']}')),
                    ],
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

// ── Expense approvals ────────────────────────────────────────────────────────

const _claimTypes = {'travel': 'Travel', 'food': 'Food', 'stay': 'Stay', 'other': 'Other'};

class ExpenseApprovalsScreen extends ConsumerStatefulWidget {
  const ExpenseApprovalsScreen({super.key});

  @override
  ConsumerState<ExpenseApprovalsScreen> createState() => _ExpenseApprovalsScreenState();
}

class _ExpenseApprovalsScreenState extends ConsumerState<ExpenseApprovalsScreen> {
  String _status = 'pending';
  late Future<List<dynamic>> _rows = _fetch();

  Future<List<dynamic>> _fetch() => ref.read(reportsRepositoryProvider).expenses({'status': _status});

  Future<void> _decide(Map c, String status) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${status == 'approved' ? 'Approve' : 'Reject'} ${_money(_n(c['amount']))}?'),
        content: TextField(controller: note, maxLength: 200, decoration: const InputDecoration(labelText: 'Note (optional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: Text(status == 'approved' ? 'Approve' : 'Reject')),
        ],
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (ok != true) return;
    try {
      await ref.read(reportsRepositoryProvider).decideExpense(c['claim_id'] as int, status, note: text);
      if (!mounted) return;
      _snack(context, 'Claim $status');
      setState(() { _rows = _fetch(); });
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Expense claims'),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'pending', label: Text('Pending')),
              ButtonSegment(value: 'approved', label: Text('Approved')),
              ButtonSegment(value: 'rejected', label: Text('Rejected')),
            ],
            selected: {_status},
            onSelectionChanged: (v) => setState(() {
              _status = v.first;
              _rows = _fetch();
            }),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<dynamic>>(
            future: _rows,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
              final rows = snap.data;
              if (rows == null) return const Center(child: CircularProgressIndicator());
              if (rows.isEmpty) return const Center(child: Text('No claims'));
              return ListView(children: [
                for (final c in rows.cast<Map>())
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text('${c['emp_name']} · ${_claimTypes[c['type']] ?? c['type']}',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          Text(_money(_n(c['amount'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ]),
                        Text([
                          '${c['claim_date']}',
                          if (c['distance_km'] != null) '${c['distance_km']} km × ₹${c['rate_per_km']}',
                          if (c['description'] != null) '${c['description']}',
                          if (c['note'] != null) 'Note: ${c['note']}',
                        ].join(' · '), style: const TextStyle(color: Colors.black54)),
                        if (c['bill_url'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: '${c['bill_url']}'.endsWith('.pdf')
                                ? const Text('Bill attached (PDF)')
                                : Image.network('${c['bill_url']}', height: 120, cacheHeight: 360, headers: fileHeaders('${c['bill_url']}')),
                          ),
                        if (_status == 'pending')
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            TextButton(onPressed: () => _decide(c, 'rejected'), child: const Text('Reject', style: TextStyle(color: _kRed))),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: _kGreen),
                              onPressed: () => _decide(c, 'approved'),
                              child: const Text('Approve'),
                            ),
                          ]),
                      ]),
                    ),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}
