import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/domain/models/employee.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/print_preview_screen.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

// Dispatch and load sheets (FEATURE_PLAN Phase 9). The admin loads invoices
// on a vehicle; whoever delivers marks each one delivered, partly delivered
// (a credit note for what came back) or refused (the invoice is cancelled).

const _kOrange = Color(0xFFE8720C);
String _rs(num v) => '₹${v.toStringAsFixed(2)}';
String _day(String? iso) => iso == null ? '' : iso.substring(0, 10);
void _say(BuildContext context, String text, {bool bad = false}) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: bad ? Colors.red : null));

String _qty(num pieces, int? qpb) {
  if (qpb == null || qpb == 0) return '${pieces.toInt()}';
  final boxes = pieces ~/ qpb, loose = pieces.toInt() % qpb;
  return loose == 0 ? '$boxes box' : boxes == 0 ? '$loose pcs' : '$boxes box + $loose pcs';
}

String _unit(Map l) => l['available_unit'] == null
    ? '${l['product_name'] ?? ''}'
    : '${l['product_name'] ?? ''} ${(l['available_unit'] as num).toString().replaceAll(RegExp(r'\.0$'), '')} ${l['measuring_unit'] ?? ''}';

bool _isAdmin(WidgetRef ref) {
  final t = ref.read(tokenProvider);
  return t.roleId == 1 && !t.fieldMode;
}

/// Dispatches: all of them for the admin, the ones to deliver for field staff.
class DispatchesScreen extends ConsumerStatefulWidget {
  const DispatchesScreen({super.key});

  @override
  ConsumerState<DispatchesScreen> createState() => _DispatchesScreenState();
}

class _DispatchesScreenState extends ConsumerState<DispatchesScreen> {
  late Future<dynamic> _rows = ref.read(apiServiceProvider).getDispatches({});
  void _reload() => setState(() { _rows = ref.read(apiServiceProvider).getDispatches({}); });

  @override
  Widget build(BuildContext context) {
    final admin = _isAdmin(ref);
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(title: Text(admin ? 'Dispatch' : 'My deliveries'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      floatingActionButton: admin
          ? FloatingActionButton.extended(
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.local_shipping_outlined),
              label: const Text('New dispatch'),
              onPressed: () async {
                if (await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const _NewDispatchScreen())) == true) _reload();
              },
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: FutureBuilder<dynamic>(
          future: _rows,
          builder: (_, snap) {
            if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(errorMessage(snap.error!)))]);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final rows = (snap.data as List).cast<Map>();
            if (rows.isEmpty) {
              return ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(admin ? 'No dispatches this fortnight. Invoice orders, then load them on a vehicle.' : 'No deliveries for you.',
                      textAlign: TextAlign.center),
                ),
              ]);
            }
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
              for (final d in rows)
                Card(
                  child: ListTile(
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => DispatchDetailScreen(dispatchId: d['dispatch_id'] as int)));
                      _reload();
                    },
                    title: Text('${_day(d['dispatch_date'])}${d['vehicle_no'] == null ? '' : ' · ${d['vehicle_no']}'}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([
                      d['emp_name'] ?? 'No one assigned',
                      '${d['invoices']} invoices · ${_rs(d['value'] as num)}',
                      'done ${(d['delivered'] as int) + (d['partial'] as int) + (d['refused'] as int)}/${d['invoices']}',
                    ].join(' · ')),
                    trailing: Chip(label: Text(d['status'] == 'open' ? 'Open' : 'Closed')),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

class _NewDispatchScreen extends ConsumerStatefulWidget {
  const _NewDispatchScreen();

  @override
  ConsumerState<_NewDispatchScreen> createState() => _NewDispatchScreenState();
}

class _NewDispatchScreenState extends ConsumerState<_NewDispatchScreen> {
  late final Future<dynamic> _ready = ref.read(apiServiceProvider).getDispatchReady();
  final _vehicle = TextEditingController();
  final Set<int> _chosen = {};
  int? _empId;
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(employeeloginViewModelProvider.notifier).getEmployeeList(ref.read(adminloginViewModelProvider).companyId ?? ''));
  }

  Future<void> _save() async {
    if (_chosen.isEmpty) return _say(context, 'Choose the invoices to load.', bad: true);
    setState(() => _saving = true);
    try {
      await ref.read(apiServiceProvider).createDispatch({
        'dispatch_date': _date.toIso8601String().substring(0, 10),
        if (_vehicle.text.trim().isNotEmpty) 'vehicle_no': _vehicle.text.trim(),
        'employee_id': ?_empId,
        'invoice_ids': _chosen.toList(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _say(context, errorMessage(e), bad: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = (ref.watch(employeeloginViewModelProvider).employeeList.value ?? const <EmployeeLogin>[])
        .where((e) => e.activeStatus == 0 && e.empId != null)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('New dispatch'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kOrange, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Load ${_chosen.length} invoices'),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.event),
              label: Text(_date.toIso8601String().substring(0, 10)),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime.now().subtract(const Duration(days: 7)),
                    lastDate: DateTime.now().add(const Duration(days: 30)));
                if (d != null) setState(() => _date = d);
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: _vehicle, maxLength: 20, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Vehicle no.', counterText: ''))),
        ]),
        DropdownButtonFormField<int?>(
          initialValue: _empId,
          decoration: const InputDecoration(labelText: 'Who delivers'),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('Not assigned (the admin marks deliveries)')),
            for (final e in staff) DropdownMenuItem<int?>(value: e.empId, child: Text(e.empName ?? '')),
          ],
          onChanged: (v) => setState(() => _empId = v),
        ),
        const SizedBox(height: 12),
        FutureBuilder<dynamic>(
          future: _ready,
          builder: (_, snap) {
            if (snap.hasError) return Text(errorMessage(snap.error!));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final rows = (snap.data as List).cast<Map>();
            if (rows.isEmpty) return const Text('No invoices waiting for delivery.');
            return Column(children: [
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _chosen.length == rows.length ? _chosen.clear() : _chosen.addAll(rows.map((r) => r['invoice_id'] as int))),
                  child: Text(_chosen.length == rows.length ? 'Clear' : 'Choose all'),
                ),
              ),
              for (final r in rows)
                CheckboxListTile(
                  value: _chosen.contains(r['invoice_id']),
                  onChanged: (v) => setState(() => v == true ? _chosen.add(r['invoice_id'] as int) : _chosen.remove(r['invoice_id'])),
                  title: Text('${r['shop_name']} · ${_rs(r['total'] as num)}'),
                  subtitle: Text('${r['invoice_no']} · ${_day(r['invoice_date'])}${r['region_name'] == null ? '' : ' · ${r['region_name']}'}'),
                ),
            ]);
          },
        ),
      ]),
    );
  }
}

class DispatchDetailScreen extends ConsumerStatefulWidget {
  final int dispatchId;
  const DispatchDetailScreen({super.key, required this.dispatchId});

  @override
  ConsumerState<DispatchDetailScreen> createState() => _DispatchDetailScreenState();
}

class _DispatchDetailScreenState extends ConsumerState<DispatchDetailScreen> {
  late Future<dynamic> _d = _load();
  Future<dynamic> _load() => ref.read(apiServiceProvider).getDispatch(widget.dispatchId);
  void _reload() => setState(() { _d = _load(); });

  Future<({double lat, double lng})?> _here() async {
    try {
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(timeLimit: Duration(seconds: 8)));
      return (lat: p.latitude, lng: p.longitude);
    } catch (_) {
      return null; // no fix: the mark is saved without it
    }
  }

  Future<void> _mark(Map inv, String status) async {
    final note = TextEditingController();
    final back = {for (final it in (inv['items'] as List).cast<Map>()) it['invoice_item_id'] as int: (TextEditingController(), TextEditingController())};
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(switch (status) { 'delivered' => 'Delivered in full?', 'partial' => 'What came back?', _ => 'Refused?' }),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(shrinkWrap: true, children: [
            if (status == 'refused') const Text('The invoice is cancelled and the goods go back into stock.'),
            if (status == 'partial') ...[
              const Text('Boxes and pieces returned per line. A credit note is made for them.'),
              for (final it in (inv['items'] as List).cast<Map>())
                Row(children: [
                  Expanded(child: Text('${_unit(it)} (${_qty(it['qty_per_box'] == null ? it['quantity'] as num : (it['quantity'] as int) * (it['qty_per_box'] as int) + (it['loose_qty'] as int), it['qty_per_box'] as int?)})', style: const TextStyle(fontSize: 13))),
                  SizedBox(width: 54, child: TextField(controller: back[it['invoice_item_id']]!.$1, keyboardType: TextInputType.number, decoration: InputDecoration(hintText: it['qty_per_box'] == null ? 'qty' : 'box'))),
                  if (it['qty_per_box'] != null) ...[
                    const SizedBox(width: 6),
                    SizedBox(width: 54, child: TextField(controller: back[it['invoice_item_id']]!.$2, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: 'pcs'))),
                  ],
                ]),
            ],
            TextField(controller: note, maxLength: 200, decoration: const InputDecoration(labelText: 'Note (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
        ],
      ),
    );
    final returns = [
      for (final e in back.entries)
        if ((int.tryParse(e.value.$1.text) ?? 0) + (int.tryParse(e.value.$2.text) ?? 0) > 0)
          {'invoice_item_id': e.key, 'quantity': int.tryParse(e.value.$1.text) ?? 0, 'loose_qty': int.tryParse(e.value.$2.text) ?? 0},
    ];
    final text = note.text.trim();
    note.dispose();
    for (final c in back.values) {
      c.$1.dispose();
      c.$2.dispose();
    }
    if (ok != true || !mounted) return;
    if (status == 'partial' && returns.isEmpty) return _say(context, 'Enter what came back.', bad: true);
    final here = await _here();
    try {
      await ref.read(apiServiceProvider).deliverDispatchInvoice(widget.dispatchId, inv['invoice_id'] as int, {
        'status': status,
        if (status == 'partial') 'returns': returns,
        if (text.isNotEmpty) 'note': text,
        if (here != null) ...{'latitude': here.lat, 'longitude': here.lng},
      });
      if (!mounted) return;
      _say(context, 'Saved.');
      _reload();
    } catch (e) {
      if (mounted) _say(context, errorMessage(e), bad: true);
    }
  }

  Future<void> _pod(Map inv) async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 60, maxWidth: 1600);
    if (x == null) return;
    try {
      await ref.read(apiServiceProvider).uploadPod(widget.dispatchId, inv['invoice_id'] as int, File(x.path));
      if (!mounted) return;
      _say(context, 'Photo saved.');
      _reload();
    } catch (e) {
      if (mounted) _say(context, errorMessage(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = _isAdmin(ref);
    return FutureBuilder<dynamic>(
      future: _d,
      builder: (_, snap) {
        final d = snap.data as Map?;
        final open = d?['status'] == 'open';
        return Scaffold(
          backgroundColor: Colors.grey[50],
          appBar: AppBar(
            title: Text(d == null ? 'Dispatch' : '${_day(d['dispatch_date'])}${d['vehicle_no'] == null ? '' : ' · ${d['vehicle_no']}'}'),
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            actions: [
              if (d != null)
                IconButton(
                  tooltip: 'Load sheet',
                  icon: const Icon(Icons.print_outlined),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PrintPreviewScreen(
                        title: 'Load sheet',
                        fileName: 'load-sheet-${d['dispatch_id']}.pdf',
                        build: (format, _) => loadSheetPdf(d, ref.read(settingsProvider).companyName ?? '', format),
                      ),
                    ),
                  ),
                ),
              if (d != null && admin && open)
                TextButton(
                  onPressed: () async {
                    try {
                      await ref.read(apiServiceProvider).closeDispatch(widget.dispatchId, {});
                      _reload();
                    } catch (e) {
                      if (context.mounted) _say(context, errorMessage(e), bad: true);
                    }
                  },
                  child: const Text('Close', style: TextStyle(color: Colors.white)),
                ),
            ],
          ),
          body: snap.hasError
              ? Center(child: Text(errorMessage(snap.error!)))
              : d == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () async => _reload(),
                      child: ListView(padding: const EdgeInsets.all(12), children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Text('To load', style: TextStyle(fontWeight: FontWeight.w700)),
                              for (final l in (d['load_sheet'] as List).cast<Map>())
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(children: [
                                    Expanded(child: Text(_unit(l))),
                                    Text(_qty(l['pieces'] as num, l['qty_per_box'] as int?), style: const TextStyle(fontWeight: FontWeight.w600)),
                                  ]),
                                ),
                            ]),
                          ),
                        ),
                        for (final inv in (d['invoices'] as List).cast<Map>())
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  CircleAvatar(radius: 12, child: Text('${inv['seq']}', style: const TextStyle(fontSize: 11))),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text('${inv['shop_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                                  Text(_rs(inv['total'] as num)),
                                ]),
                                Text([inv['invoice_no'], inv['address'], inv['mobile_no']].whereType<String>().join(' · '),
                                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                                if (inv['delivery_status'] != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      switch (inv['delivery_status']) {
                                        'delivered' => 'Delivered',
                                        'partial' => 'Part delivered${inv['cn_no'] == null ? '' : ' · credit note ${inv['cn_no']}'}',
                                        _ => 'Refused (invoice cancelled)',
                                      } +
                                          (inv['note'] == null ? '' : ' · ${inv['note']}') +
                                          (inv['pod_url'] == null ? '' : ' · photo saved'),
                                      style: TextStyle(fontWeight: FontWeight.w600, color: inv['delivery_status'] == 'refused' ? Colors.red : Colors.green),
                                    ),
                                  ),
                                if (open && inv['delivery_status'] == null)
                                  Wrap(spacing: 4, children: [
                                    TextButton(onPressed: () => _mark(inv, 'delivered'), child: const Text('Delivered')),
                                    TextButton(onPressed: () => _mark(inv, 'partial'), child: const Text('Part')),
                                    TextButton(onPressed: () => _mark(inv, 'refused'), child: const Text('Refused', style: TextStyle(color: Colors.red))),
                                    if (admin)
                                      TextButton(
                                        onPressed: () async {
                                          try {
                                            await ref.read(apiServiceProvider).removeDispatchInvoice(widget.dispatchId, inv['invoice_id'] as int);
                                            _reload();
                                          } catch (e) {
                                            if (context.mounted) _say(context, errorMessage(e), bad: true);
                                          }
                                        },
                                        child: const Text('Take off'),
                                      ),
                                  ]),
                                if (inv['delivery_status'] != null && inv['delivery_status'] != 'refused' && inv['pod_url'] == null)
                                  TextButton.icon(onPressed: () => _pod(inv), icon: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Add proof photo')),
                              ]),
                            ),
                          ),
                      ]),
                    ),
        );
      },
    );
  }
}

pw.Font? _devanagari;

/// The load sheet: what to put on the vehicle, then the drops in order.
Future<Uint8List> loadSheetPdf(Map d, String company, PdfPageFormat format) async {
  _devanagari ??= pw.Font.ttf(await rootBundle.load('asset/fonts/NotoSansDevanagari-Regular.ttf'));
  final theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold(), fontFallback: [_devanagari!]);
  final doc = pw.Document();
  pw.Widget cell(String t, {bool bold = false, bool right = false}) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text(t, textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
            style: pw.TextStyle(fontSize: 9, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
      );
  final load = (d['load_sheet'] as List).cast<Map>();
  final invoices = (d['invoices'] as List).cast<Map>().where((i) => i['invoice_status'] == 'active').toList();
  doc.addPage(pw.MultiPage(
    pageFormat: format,
    theme: theme,
    margin: const pw.EdgeInsets.all(24),
    footer: (c) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}  |  Powered by Vengurlatech', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700)),
    ),
    build: (_) => [
      pw.Text(company, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
      pw.Text('Load sheet · ${_day(d['dispatch_date'])}${d['vehicle_no'] == null ? '' : ' · ${d['vehicle_no']}'}'
          '${d['emp_name'] == null ? '' : ' · ${d['emp_name']}'}', style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 10),
      pw.Table(border: pw.TableBorder.all(width: 0.5), columnWidths: const {0: pw.FlexColumnWidth(4), 1: pw.FlexColumnWidth(2)}, children: [
        pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey300), children: [cell('Item', bold: true), cell('Quantity', bold: true, right: true)]),
        for (final l in load) pw.TableRow(children: [cell(_unit(l)), cell(_qty(l['pieces'] as num, l['qty_per_box'] as int?), right: true)]),
      ]),
      pw.SizedBox(height: 14),
      pw.Text('Drops (${invoices.length})', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Table(border: pw.TableBorder.all(width: 0.5), columnWidths: const {
        0: pw.FixedColumnWidth(22), 1: pw.FlexColumnWidth(3), 2: pw.FlexColumnWidth(2), 3: pw.FlexColumnWidth(1.5), 4: pw.FlexColumnWidth(2),
      }, children: [
        pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey300), children: [
          cell('#', bold: true), cell('Shop', bold: true), cell('Invoice', bold: true), cell('Amount', bold: true, right: true), cell('Received by', bold: true),
        ]),
        for (final i in invoices)
          pw.TableRow(children: [
            cell('${i['seq']}'),
            cell('${i['shop_name']}${i['address'] == null ? '' : '\n${i['address']}'}'),
            cell('${i['invoice_no']}'),
            cell('Rs.${(i['total'] as num).toStringAsFixed(2)}', right: true),
            cell(''),
          ]),
      ]),
    ],
  ));
  return doc.save();
}
