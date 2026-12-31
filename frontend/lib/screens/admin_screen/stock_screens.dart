import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/employee.dart';
import 'package:order_booking_app/domain/models/stock.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';

// Stock and purchases for the admin (FEATURE_PLAN Phase 5). Online.

const _kOrange = Color(0xFFE8720C);
const _kRed = Color(0xFFDC2626);
const _kGreen = Color(0xFF16A34A);

String _money(double v) => '₹${v.toStringAsFixed(2)}';
String _today() => nowIst().toIso8601String().substring(0, 10);
String _d(String? iso) => iso == null || iso.length < 10 ? (iso ?? '') : iso.substring(0, 10);

void _snack(BuildContext context, String text, {bool error = false}) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? _kRed : _kGreen));

AppBar _bar(String title, {List<Widget>? actions}) =>
    AppBar(title: Text(title), backgroundColor: _kOrange, foregroundColor: Colors.white, actions: actions);

// ── Stock ────────────────────────────────────────────────────────────────────

class StockScreen extends ConsumerStatefulWidget {
  const StockScreen({super.key});

  @override
  ConsumerState<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends ConsumerState<StockScreen> {
  late Future<StockSummary> _summary = ref.read(stockRepositoryProvider).summary();
  final _search = TextEditingController();
  bool _lowOnly = false;

  void _reload() => setState(() { _summary = ref.read(stockRepositoryProvider).summary(); });

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openUnit(StockUnit u) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UnitSheet(unit: u),
    );
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Stock', actions: [
        IconButton(
          tooltip: 'Day book',
          icon: const Icon(Icons.menu_book_outlined),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StockBookScreen())),
        ),
        if (ref.watch(settingsProvider).vanSalesEnabled)
          IconButton(
            tooltip: 'Vans',
            icon: const Icon(Icons.airport_shuttle_outlined),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const VansScreen()));
              _reload();
            },
          ),
        if (ref.watch(settingsProvider).batchTrackingEnabled)
          IconButton(
            tooltip: 'Expiry',
            icon: const Icon(Icons.event_busy_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExpiryScreen())),
          ),
        IconButton(
          tooltip: 'Purchases',
          icon: const Icon(Icons.local_shipping_outlined),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchasesScreen()));
            _reload();
          },
        ),
      ]),
      body: FutureBuilder<StockSummary>(
        future: _summary,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))));
          final s = snap.data;
          if (s == null) return const Center(child: CircularProgressIndicator());
          final q = _search.text.trim().toLowerCase();
          final rows = [
            for (final u in s.units)
              if ((q.isEmpty || u.label.toLowerCase().contains(q)) && (!_lowOnly || u.isLow)) u,
          ];
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            // Rows build as they scroll in, not all on every keystroke.
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: rows.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                              isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Product', border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(label: const Text('Low'), selected: _lowOnly, onSelected: (v) => setState(() => _lowOnly = v)),
                    ]),
                    const SizedBox(height: 8),
                    Text('Stock value ${_money(s.value)} at purchase cost', style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                  ]);
                }
                final u = rows[i - 1];
                return Card(
                  child: ListTile(
                    onTap: () => _openUnit(u),
                    title: Text(u.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text([
                      if (u.avgCost != null) 'cost ${_money(u.avgCost!)}/pc',
                      if (u.nextExpiry != null) 'expires ${_d(u.nextExpiry)}',
                      if (u.lowStockThreshold != null) 'low at ${u.lowStockThreshold!.round()}',
                      if (u.vanQty > 0) '${piecesLabel(u.vanQty, u.qtyPerBox)} on vans',
                    ].join(' · ')),
                    trailing: Text(
                      u.isTracked ? piecesLabel(u.stockQty!, u.qtyPerBox) : 'Not tracked',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: !u.isTracked ? Colors.black38 : (u.stockQty! < 0 || u.isLow ? _kRed : null),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// One unit: opening stock (untracked), count, damage, and its history.
class _UnitSheet extends ConsumerStatefulWidget {
  final StockUnit unit;
  const _UnitSheet({required this.unit});

  @override
  ConsumerState<_UnitSheet> createState() => _UnitSheetState();
}

class _UnitSheetState extends ConsumerState<_UnitSheet> {
  late String _mode = widget.unit.isTracked ? 'count' : 'opening';
  final _boxes = TextEditingController();
  final _pieces = TextEditingController();
  final _note = TextEditingController();
  int? _batchId;
  late final Future<List<StockBatch>> _batches = ref.read(settingsProvider).batchTrackingEnabled
      ? ref.read(stockRepositoryProvider).batches(subItemId: widget.unit.subItemId)
      : Future.value(const []);
  bool _saving = false;

  int get _qty => unitsOf(int.tryParse(_boxes.text) ?? 0, int.tryParse(_pieces.text) ?? 0, widget.unit.qtyPerBox);

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(stockRepositoryProvider).adjust(widget.unit.subItemId, _mode, _qty, batchId: _batchId, note: _note.text.trim());
      if (!mounted) return;
      _snack(context, 'Stock updated');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.unit;
    final qpb = u.qtyPerBox ?? 0;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(u.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text(
              !u.isTracked
                  ? 'Not tracked yet: enter its opening stock'
                  : 'In stock: ${piecesLabel(u.stockQty!, u.qtyPerBox)}'
                      '${u.vanQty > 0 ? ' (godown ${piecesLabel(u.stockQty! - u.vanQty, u.qtyPerBox)}, vans ${piecesLabel(u.vanQty, u.qtyPerBox)})' : ''}',
              style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              if (!u.isTracked) const ButtonSegment(value: 'opening', label: Text('Opening')),
              const ButtonSegment(value: 'count', label: Text('Count')),
              const ButtonSegment(value: 'damage', label: Text('Damage')),
            ],
            selected: {_mode},
            onSelectionChanged: (v) => setState(() => _mode = v.first),
          ),
          const SizedBox(height: 4),
          Text(
            switch (_mode) {
              'opening' => 'What is on the shelf now. Tracking starts from here.',
              'count' => u.vanQty > 0
                  ? 'What you counted in the godown (the vans\' stock is kept); the difference is booked as an adjustment.'
                  : 'What you counted; the difference is booked as an adjustment.',
              _ => 'Pieces written off (broken, expired).',
            },
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _boxes,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: qpb > 0 ? 'Boxes' : 'Pieces', isDense: true, border: const OutlineInputBorder()),
              ),
            ),
            if (qpb > 0) ...[
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _pieces,
                  keyboardType: TextInputType.number,
                  inputFormatters: digits,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Pieces', isDense: true, border: OutlineInputBorder()),
                ),
              ),
            ],
          ]),
          FutureBuilder<List<StockBatch>>(
            future: _batches,
            builder: (_, snap) {
              final list = snap.data ?? const <StockBatch>[];
              if (list.isEmpty || _mode == 'opening') return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: DropdownButtonFormField<int?>(
                  value: _batchId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Batch', isDense: true, border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('Whole unit')),
                    for (final b in list)
                      DropdownMenuItem<int?>(
                        value: b.batchId,
                        child: Text('${b.batchNo} · ${piecesLabel(b.qtyRemaining, b.qtyPerBox)}'
                            '${b.expiryDate != null ? ' · exp ${_d(b.expiryDate)}' : ''}'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _batchId = v),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Note (optional)', isDense: true, border: OutlineInputBorder()),
          ),
          Row(children: [
            TextButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _UnitHistoryScreen(unit: u))),
              icon: const Icon(Icons.history),
              label: const Text('History'),
            ),
            const Spacer(),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _kOrange),
              onPressed: _saving || (_mode == 'damage' && _qty == 0) ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save ${piecesLabel(_qty, u.qtyPerBox)}'),
            ),
          ]),
        ]),
      ),
    );
  }
}

const _typeLabel = {
  'opening': 'Opening',
  'purchase': 'Purchase',
  'sale': 'Sale',
  'cancel': 'Cancelled',
  'return': 'Return',
  'adjust': 'Count',
  'damage': 'Damage',
};

class _UnitHistoryScreen extends ConsumerWidget {
  final StockUnit unit;
  const _UnitHistoryScreen({required this.unit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final to = _today();
    final from = DateTime.parse(to).subtract(const Duration(days: 90)).toIso8601String().substring(0, 10);
    return Scaffold(
      appBar: _bar(unit.label),
      body: FutureBuilder<StockBook>(
        future: ref.read(stockRepositoryProvider).book(from: from, to: to, subItemId: unit.subItemId),
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final b = snap.data;
          if (b == null) return const Center(child: CircularProgressIndicator());
          final rows = b.rows ?? const <StockMovement>[];
          final opening = b.units.isEmpty ? 0.0 : b.units.first.opening;
          return ListView(padding: const EdgeInsets.all(12), children: [
            Text('Last 90 days · opening ${piecesLabel(opening, unit.qtyPerBox)}', style: const TextStyle(color: Colors.black54)),
            for (final m in rows)
              ListTile(
                dense: true,
                title: Text('${_typeLabel[m.type] ?? m.type}${m.batchNo != null ? ' · ${m.batchNo}' : ''}'),
                subtitle: Text('${_d(m.movementDate)}${m.note != null ? ' · ${m.note}' : ''}'),
                trailing: Text('${m.qty > 0 ? '+' : ''}${m.qty.round()}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: m.qty < 0 ? _kRed : _kGreen)),
              ),
            if (b.units.isNotEmpty)
              ListTile(
                title: const Text('Closing', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: Text(piecesLabel(b.units.first.closing, unit.qtyPerBox), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ]);
        },
      ),
    );
  }
}

// ── Day book ─────────────────────────────────────────────────────────────────

class StockBookScreen extends ConsumerStatefulWidget {
  const StockBookScreen({super.key});

  @override
  ConsumerState<StockBookScreen> createState() => _StockBookScreenState();
}

class _StockBookScreenState extends ConsumerState<StockBookScreen> {
  late String _to = _today();
  late String _from = '${_to.substring(0, 8)}01';
  late Future<StockBook> _book = _fetch();

  Future<StockBook> _fetch() => ref.read(stockRepositoryProvider).book(from: _from, to: _to);

  Future<void> _pick() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: DateTime.parse(_from), end: DateTime.parse(_to)),
    );
    if (r == null) return;
    setState(() {
      _from = r.start.toIso8601String().substring(0, 10);
      _to = r.end.toIso8601String().substring(0, 10);
      _book = _fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Stock day book', actions: [IconButton(icon: const Icon(Icons.date_range), onPressed: _pick)]),
      body: FutureBuilder<StockBook>(
        future: _book,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final b = snap.data;
          if (b == null) return const Center(child: CircularProgressIndicator());
          return ListView(padding: const EdgeInsets.all(12), children: [
            Text('${_d(_from)} to ${_d(_to)}', style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            _BookTable(units: b.units, empty: 'No stock moved yet'),
          ]);
        },
      ),
    );
  }
}

/// Opening / In / Out / Closing per unit (the day book, a van's day).
class _BookTable extends StatelessWidget {
  final List<StockBookUnit> units;
  final String empty;
  const _BookTable({required this.units, required this.empty});

  @override
  Widget build(BuildContext context) {
    Widget cell(String t, {bool bold = false, Color? color}) => Expanded(
          child: Text(t,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.w700 : null, color: color)),
        );
    return Column(children: [
      Row(children: [
        const Expanded(flex: 3, child: Text('Product', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
        cell('Opening', bold: true),
        cell('In', bold: true),
        cell('Out', bold: true),
        cell('Closing', bold: true),
      ]),
      const Divider(),
      if (units.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(empty))),
      for (final u in units)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(flex: 3, child: Text(u.label, style: const TextStyle(fontSize: 12))),
            cell(piecesLabel(u.opening, u.qtyPerBox)),
            cell(piecesLabel(u.qtyIn, u.qtyPerBox)),
            cell(piecesLabel(u.qtyOut, u.qtyPerBox)),
            cell(piecesLabel(u.closing, u.qtyPerBox), bold: true, color: u.closing < 0 ? _kRed : null),
          ]),
        ),
    ]);
  }
}

// ── Van stock (migration 039) ────────────────────────────────────────────────

/// Admin: the vans ever loaded; "Load a van" starts one for any field user.
class VansScreen extends ConsumerStatefulWidget {
  const VansScreen({super.key});

  @override
  ConsumerState<VansScreen> createState() => _VansScreenState();
}

class _VansScreenState extends ConsumerState<VansScreen> {
  late Future<List<Map<String, dynamic>>> _vans = ref.read(stockRepositoryProvider).vans();

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(employeeloginViewModelProvider.notifier).getEmployeeList(ref.read(adminloginViewModelProvider).companyId ?? ''));
  }

  Future<void> _open(int empId, String? name) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => VanBookScreen(empId: empId, title: name, canEdit: true)));
    if (mounted) setState(() { _vans = ref.read(stockRepositoryProvider).vans(); });
  }

  Future<void> _pick() async {
    final staff = (ref.read(employeeloginViewModelProvider).employeeList.value ?? const <EmployeeLogin>[])
        .where((e) => e.activeStatus == 0 && e.empId != null)
        .toList();
    // 'me': the owner's own van, the field account their Field work sells from.
    final e = await showModalBottomSheet<Object>(
      context: context,
      builder: (_) => ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('Whose van?', style: TextStyle(fontWeight: FontWeight.w700))),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: const Text('My van (you)'),
          onTap: () => Navigator.pop(context, 'me'),
        ),
        if (staff.isEmpty) const ListTile(title: Text('No active field staff')),
        for (final s in staff) ListTile(title: Text(s.empName ?? ''), onTap: () => Navigator.pop(context, s)),
      ]),
    );
    if (e is EmployeeLogin) return _open(e.empId!, e.empName);
    if (e != 'me') return;
    try {
      // Creates the owner's field account on first use, as Field work does.
      final me = (await ref.read(apiServiceProvider).fetchMyEmployeeInfo()).first;
      await _open(me.empId!, 'My van');
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(err)), backgroundColor: Colors.red));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Vans'),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        onPressed: _pick,
        icon: const Icon(Icons.add),
        label: const Text('Load a van'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _vans,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) {
            return const Center(
                child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('No van loaded yet. Load one: its van sales then come off it, and what is left carries to the next day.',
                        textAlign: TextAlign.center)));
          }
          return ListView(padding: const EdgeInsets.only(bottom: 80), children: [
            for (final v in list)
              ListTile(
                leading: const Icon(Icons.airport_shuttle_outlined),
                title: Text('${v['emp_name'] ?? ''}'),
                subtitle: Text('${v['units']} products · last loaded ${_d(v['last_load'] as String?)}'
                    '${(v['short'] as num? ?? 0) > 0 ? ' · ${v['short']} sold short' : ''}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(v['employee_id'] as int, v['emp_name'] as String?),
              ),
          ]);
        },
      ),
    );
  }
}

/// One van's day: opening (what was left the day before), in, out, closing.
/// [canEdit]: the admin's Load / Unload / Count.
class VanBookScreen extends ConsumerStatefulWidget {
  final int empId;
  final String? title;
  final bool canEdit;
  const VanBookScreen({super.key, required this.empId, this.title, this.canEdit = false});

  @override
  ConsumerState<VanBookScreen> createState() => _VanBookScreenState();
}

class _VanBookScreenState extends ConsumerState<VanBookScreen> {
  String _date = _today();
  late Future<StockBook> _book = _fetch();

  Future<StockBook> _fetch() => ref.read(stockRepositoryProvider).vanBook(widget.empId, _date);
  void _reload() => setState(() { _book = _fetch(); });

  Future<void> _pick() async {
    final d = await showDatePicker(
        context: context, initialDate: DateTime.parse(_date), firstDate: DateTime(2020), lastDate: DateTime.now());
    if (d == null) return;
    _date = d.toIso8601String().substring(0, 10);
    _reload();
  }

  Future<void> _move() async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _VanMoveSheet(empId: widget.empId),
    );
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar(widget.title ?? 'Van stock', actions: [IconButton(icon: const Icon(Icons.event), onPressed: _pick)]),
      floatingActionButton: widget.canEdit
          ? FloatingActionButton.extended(
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              onPressed: _move,
              icon: const Icon(Icons.playlist_add),
              label: const Text('Load'),
            )
          : null,
      body: FutureBuilder<StockBook>(
        future: _book,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final b = snap.data;
          if (b == null) return const Center(child: CircularProgressIndicator());
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 80), children: [
              Text('${_d(_date)} · opening is what was left on the van the day before',
                  style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 8),
              _BookTable(units: b.units, empty: 'Nothing on this van'),
            ]),
          );
        },
      ),
    );
  }
}

/// Load (from the godown), unload (back to it) or count a van, many units at
/// once: the admin for any van, a field user for their own. With godown stock
/// off, only the van moves and any unit loads.
class _VanMoveSheet extends ConsumerStatefulWidget {
  final int empId;
  const _VanMoveSheet({required this.empId});

  @override
  ConsumerState<_VanMoveSheet> createState() => _VanMoveSheetState();
}

class _VanMoveSheetState extends ConsumerState<_VanMoveSheet> {
  String _mode = 'load';
  final _search = TextEditingController();
  final _note = TextEditingController();
  // Boxes and pieces typed per unit.
  final Map<int, (TextEditingController, TextEditingController)> _typed = {};
  late final bool _godown = ref.read(settingsProvider).inventoryEnabled;
  /// The admin at the office sees the godown; a field user (no stock screens)
  /// picks from their catalogue.
  late final bool _office = ref.read(tokenProvider).roleId == 1 && !ref.read(tokenProvider).fieldMode;
  /// The units that can go on a van (with the godown on, tracked ones), and
  /// what this van holds of each now.
  late final Future<(List<StockUnit>, Map<int, double>)> _data = () async {
    final repo = ref.read(stockRepositoryProvider);
    final van = await repo.vanBook(widget.empId, _today());
    final List<StockUnit> units;
    if (_office) {
      units = (await repo.summary()).units;
    } else {
      final products = ref.read(productViewModelProvider.notifier);
      await products.fetchProductList(ref.read(adminloginViewModelProvider).companyId ?? '');
      units = [
        for (final p in ref.read(productViewModelProvider).productList?.valueOrNull ?? const <Product>[])
          for (final u in p.subtypes)
            if (u.subItemId != null)
              StockUnit(
                subItemId: u.subItemId!,
                productName: p.productName,
                measuringUnit: u.measuringUnit,
                availableUnit: u.availableUnit,
                qtyPerBox: u.quantityPerBox ?? p.quantityPerBox,
                stockQty: u.stockQty,
              ),
      ];
    }
    return (
      units.where((u) => !_godown || u.isTracked).toList(),
      {for (final u in van.units) u.subItemId: u.closing},
    );
  }();
  bool _saving = false;

  @override
  void dispose() {
    _search.dispose();
    _note.dispose();
    for (final (b, p) in _typed.values) {
      b.dispose();
      p.dispose();
    }
    super.dispose();
  }

  (TextEditingController, TextEditingController) _of(int sid) =>
      _typed.putIfAbsent(sid, () => (TextEditingController(), TextEditingController()));

  /// sub_item_id -> pieces, for the units typed in (a count of 0 counts).
  Map<int, int> _lines(List<StockUnit> units) => {
        for (final u in units)
          if (_typed[u.subItemId] case (final b, final p) when b.text.isNotEmpty || p.text.isNotEmpty)
            if (unitsOf(int.tryParse(b.text) ?? 0, int.tryParse(p.text) ?? 0, u.qtyPerBox) case final n when n > 0 || _mode == 'count')
              u.subItemId: n,
      };

  Future<void> _save(List<StockUnit> units) async {
    final lines = _lines(units);
    if (lines.isEmpty) return _snack(context, 'Enter the boxes or pieces first.', error: true);
    setState(() => _saving = true);
    try {
      await ref.read(stockRepositoryProvider).vanMove(widget.empId, _mode, lines, note: _note.text.trim());
      if (!mounted) return;
      _snack(context, 'Van stock updated');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    Widget box(TextEditingController c, String label) => SizedBox(
          width: 64,
          child: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            inputFormatters: digits,
            textAlign: TextAlign.center,
            // The theme's wide content padding leaves no room for digits in a 64px box.
            decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
          ),
        );
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
        child: FutureBuilder<(List<StockUnit>, Map<int, double>)>(
          future: _data,
          builder: (_, snap) {
            if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
            final data = snap.data;
            if (data == null) return const Center(child: CircularProgressIndicator());
            final (all, van) = data;
            final q = _search.text.trim().toLowerCase();
            final units = [
              for (final u in all)
                if ((q.isEmpty || u.label.toLowerCase().contains(q)) && (_mode != 'unload' || (van[u.subItemId] ?? 0) > 0)) u,
            ];
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'load', label: Text('Load')),
                  ButtonSegment(value: 'unload', label: Text('Unload')),
                  ButtonSegment(value: 'count', label: Text('Count')),
                ],
                selected: {_mode},
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
              const SizedBox(height: 4),
              Text(
                switch (_mode) {
                  'load' when _godown => 'Put on the van from the godown. What is left from earlier days stays on it.',
                  'load' => 'Put on the van. What is left from earlier days stays on it.',
                  'unload' when _godown => 'Taken off the van, back into the godown.',
                  'unload' => 'Taken off the van.',
                  _ when _godown => 'What is on the van now. A difference also corrects the company stock.',
                  _ => 'What is on the van now.',
                },
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Product', border: OutlineInputBorder()),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: units.length,
                  itemBuilder: (_, i) {
                    final u = units[i];
                    final (b, p) = _of(u.subItemId);
                    final qpb = u.qtyPerBox ?? 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(u.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text(
                              '${_godown && _office ? 'godown ${piecesLabel(u.stockQty! - u.vanQty, u.qtyPerBox)} · ' : ''}'
                              'van ${piecesLabel(van[u.subItemId] ?? 0, u.qtyPerBox)}',
                              style: const TextStyle(fontSize: 12, color: Colors.black54),
                            ),
                          ]),
                        ),
                        box(b, qpb > 0 ? 'Box' : 'Pcs'),
                        if (qpb > 0) ...[const SizedBox(width: 6), box(p, 'Pcs')],
                      ]),
                    );
                  },
                ),
              ),
              TextField(
                controller: _note,
                maxLength: 200,
                decoration: const InputDecoration(labelText: 'Note (optional)', isDense: true, border: OutlineInputBorder()),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _kOrange),
                  onPressed: _saving ? null : () => _save(all),
                  child: Text(_saving ? 'Saving…' : 'Save'),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

// ── Expiry ───────────────────────────────────────────────────────────────────

class ExpiryScreen extends ConsumerStatefulWidget {
  const ExpiryScreen({super.key});

  @override
  ConsumerState<ExpiryScreen> createState() => _ExpiryScreenState();
}

class _ExpiryScreenState extends ConsumerState<ExpiryScreen> {
  int _days = 30;
  late Future<List<StockBatch>> _batches = ref.read(stockRepositoryProvider).batches(days: _days);

  @override
  Widget build(BuildContext context) {
    final today = _today();
    return Scaffold(
      appBar: _bar('Batches and expiry'),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 30, label: Text('30 days')),
              ButtonSegment(value: 60, label: Text('60 days')),
              ButtonSegment(value: 90, label: Text('90 days')),
            ],
            selected: {_days},
            onSelectionChanged: (v) => setState(() {
              _days = v.first;
              _batches = ref.read(stockRepositoryProvider).batches(days: _days);
            }),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<StockBatch>>(
            future: _batches,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
              final list = snap.data;
              if (list == null) return const Center(child: CircularProgressIndicator());
              if (list.isEmpty) return const Center(child: Text('Nothing expires in these days'));
              return ListView(children: [
                for (final b in list)
                  ListTile(
                    title: Text('${b.productName ?? ''} · ${b.batchNo}'),
                    subtitle: Text('${piecesLabel(b.qtyRemaining, b.qtyPerBox)}'
                        '${b.unitCost != null ? ' · worth ${_money(b.qtyRemaining * b.unitCost!)}' : ''}'),
                    trailing: Text(_d(b.expiryDate),
                        style: TextStyle(fontWeight: FontWeight.w700, color: (b.expiryDate ?? '').compareTo(today) < 0 ? _kRed : null)),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

// ── Purchases ────────────────────────────────────────────────────────────────

class PurchasesScreen extends ConsumerStatefulWidget {
  const PurchasesScreen({super.key});

  @override
  ConsumerState<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends ConsumerState<PurchasesScreen> {
  late Future<List<Purchase>> _list = ref.read(stockRepositoryProvider).purchases({});

  Future<void> _open([int? purchaseId]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PurchaseFormScreen(purchaseId: purchaseId)),
    );
    if (changed == true) setState(() { _list = ref.read(stockRepositoryProvider).purchases({}); });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _bar('Purchases'),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        onPressed: () => _open(),
        icon: const Icon(Icons.add),
        label: const Text('New purchase'),
      ),
      body: FutureBuilder<List<Purchase>>(
        future: _list,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) return const Center(child: Text('No purchases yet'));
          return ListView(padding: const EdgeInsets.only(bottom: 80), children: [
            for (final p in list)
              ListTile(
                onTap: () => _open(p.purchaseId),
                title: Text('${p.supplierName} · ${p.billNo}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${_d(p.billDate)} · ${p.paymentStatus}'),
                trailing: Text(_money(p.total), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ]);
        },
      ),
    );
  }
}

class _LineDraft {
  StockUnit? unit;
  final boxes = TextEditingController();
  final pieces = TextEditingController();
  final free = TextEditingController();
  final rate = TextEditingController();
  final disc = TextEditingController();
  final batch = TextEditingController();
  double? taxRate;
  String? expiry;

  int get qpb => unit?.qtyPerBox ?? 0;
  MoneyLine toMoneyLine() => MoneyLine(
        price: double.tryParse(rate.text.trim()) ?? 0,
        quantity: int.tryParse(boxes.text.trim()) ?? 0,
        looseQty: qpb > 0 ? int.tryParse(pieces.text.trim()) ?? 0 : 0,
        qtyPerBox: qpb > 0 ? qpb : null,
        discountPct: double.tryParse(disc.text.trim()) ?? 0,
        taxRate: taxRate,
      );
}

/// A supplier's bill, entered in boxes. Priced as the server will (core/money.dart).
class PurchaseFormScreen extends ConsumerStatefulWidget {
  final int? purchaseId;
  const PurchaseFormScreen({super.key, this.purchaseId});

  @override
  ConsumerState<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends ConsumerState<PurchaseFormScreen> {
  final _supplier = TextEditingController();
  final _gstin = TextEditingController();
  final _billNo = TextEditingController();
  final _paid = TextEditingController();
  final _notes = TextEditingController();
  String _date = _today();
  bool _itc = true;
  String _payment = 'unpaid';
  final _lines = <_LineDraft>[_LineDraft()];
  List<StockUnit> _units = const [];
  List<String> _suppliers = const [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(stockRepositoryProvider);
    try {
      final units = (await repo.summary()).units;
      final suppliers = await repo.suppliers();
      Purchase? p;
      if (widget.purchaseId != null) p = await repo.purchase(widget.purchaseId!);
      if (!mounted) return;
      setState(() {
        _units = units;
        _suppliers = suppliers;
        if (p != null) {
          _supplier.text = p.supplierName;
          _gstin.text = p.supplierGstin ?? '';
          _billNo.text = p.billNo;
          _date = _d(p.billDate);
          _itc = p.itcEligible;
          _payment = p.paymentStatus;
          _paid.text = p.amountPaid == 0 ? '' : p.amountPaid.toStringAsFixed(2);
          _notes.text = p.notes ?? '';
          _lines
            ..clear()
            ..addAll([
              for (final i in p.items)
                _LineDraft()
                  ..unit = units.where((u) => u.subItemId == i['sub_item_id']).firstOrNull
                  ..boxes.text = '${i['quantity']}'
                  ..pieces.text = (i['loose_qty'] ?? 0) == 0 ? '' : '${i['loose_qty']}'
                  ..free.text = (i['free_qty'] ?? 0) == 0 ? '' : '${i['free_qty']}'
                  ..rate.text = '${i['rate']}'
                  ..disc.text = (i['discount_pct'] ?? 0) == 0 ? '' : '${i['discount_pct']}'
                  ..taxRate = (i['tax_rate'] as num?)?.toDouble()
                  ..batch.text = i['batch_no'] as String? ?? ''
                  ..expiry = _d(i['expiry_date'] as String?).isEmpty ? null : _d(i['expiry_date'] as String?),
            ]);
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack(context, errorMessage(e), error: true);
    }
  }

  PricedOrder get _priced => priceOrder([for (final l in _lines) l.toMoneyLine()], gst: true);

  // A Bluetooth scanner types the code and Enter (keyboard mode, as in
  // Billing Software): the unit is added, or one more box if already there.
  final _scan = TextEditingController();
  final _scanFocus = FocusNode();

  void _onScan(String code) {
    final c = code.trim();
    _scan.clear();
    _scanFocus.requestFocus();
    if (c.isEmpty) return;
    final unit = _units.where((u) => u.barcode == c).firstOrNull;
    if (unit == null) return _snack(context, 'No product has barcode $c', error: true);
    setState(() {
      final existing = _lines.where((l) => l.unit?.subItemId == unit.subItemId).firstOrNull;
      if (existing != null) {
        existing.boxes.text = '${(int.tryParse(existing.boxes.text) ?? 0) + 1}';
      } else {
        var line = _lines.where((l) => l.unit == null).firstOrNull;
        if (line == null) _lines.add(line = _LineDraft());
        line
          ..unit = unit
          ..boxes.text = '1';
      }
    });
  }

  @override
  void dispose() {
    _scan.dispose();
    _scanFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_supplier.text.trim().isEmpty || _billNo.text.trim().isEmpty) {
      return _snack(context, 'Enter the supplier and the bill number.', error: true);
    }
    final gstin = _gstin.text.trim().toUpperCase();
    if (gstin.isNotEmpty && !gstinValid(gstin)) return _snack(context, 'That GSTIN is not valid.', error: true);
    final lines = [for (final l in _lines) if (l.unit != null) l];
    if (lines.isEmpty) return _snack(context, 'Add at least one product.', error: true);
    final body = {
      'supplier_name': _supplier.text.trim(),
      if (gstin.isNotEmpty) 'supplier_gstin': gstin,
      'bill_no': _billNo.text.trim(),
      'bill_date': _date,
      'itc_eligible': _itc,
      'payment_status': _payment,
      'amount_paid': double.tryParse(_paid.text.trim()) ?? 0,
      if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      'lines': [
        for (final l in lines)
          {
            'sub_item_id': l.unit!.subItemId,
            'quantity': int.tryParse(l.boxes.text.trim()) ?? 0,
            'loose_qty': l.qpb > 0 ? int.tryParse(l.pieces.text.trim()) ?? 0 : 0,
            'free_qty': int.tryParse(l.free.text.trim()) ?? 0,
            'rate': double.tryParse(l.rate.text.trim()) ?? 0,
            'discount_pct': double.tryParse(l.disc.text.trim()) ?? 0,
            'tax_rate': l.taxRate,
            if (l.batch.text.trim().isNotEmpty) 'batch_no': l.batch.text.trim(),
            if (l.expiry != null) 'expiry_date': l.expiry,
          },
      ],
    };
    setState(() => _saving = true);
    try {
      await ref.read(stockRepositoryProvider).savePurchase(body, purchaseId: widget.purchaseId);
      if (!mounted) return;
      _snack(context, 'Purchase saved');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this purchase?'),
        content: const Text('Its goods leave stock again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: _kRed))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(stockRepositoryProvider).deletePurchase(widget.purchaseId!);
      if (!mounted) return;
      _snack(context, 'Purchase deleted');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(context, errorMessage(e), error: true);
    }
  }

  Future<void> _pickDate(void Function(String) set, {String? initial, bool future = false}) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial != null ? DateTime.parse(initial) : now,
      firstDate: DateTime(2020),
      lastDate: future ? DateTime(now.year + 10) : now,
    );
    if (d != null) setState(() => set(d.toIso8601String().substring(0, 10)));
  }

  @override
  Widget build(BuildContext context) {
    final batches = ref.watch(settingsProvider).batchTrackingEnabled;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final money = [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))];
    InputDecoration deco(String label) => InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder());
    final p = _loading ? null : _priced;
    return Scaffold(
      appBar: _bar(widget.purchaseId == null ? 'New purchase' : 'Purchase', actions: [
        if (widget.purchaseId != null) IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: _delete),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(12), children: [
              Autocomplete<String>(
                initialValue: TextEditingValue(text: _supplier.text),
                optionsBuilder: (v) => _suppliers.where((s) => s.toLowerCase().contains(v.text.toLowerCase())),
                onSelected: (s) => _supplier.text = s,
                fieldViewBuilder: (_, c, f, __) => TextField(
                  controller: c,
                  focusNode: f,
                  onChanged: (v) => _supplier.text = v,
                  decoration: deco('Supplier'),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _billNo, decoration: deco('Bill no.'))),
                const SizedBox(width: 8),
                TextButton.icon(
                  icon: const Icon(Icons.event, size: 18),
                  label: Text(_date),
                  onPressed: () => _pickDate((d) => _date = d, initial: _date),
                ),
              ]),
              const SizedBox(height: 8),
              TextField(controller: _gstin, textCapitalization: TextCapitalization.characters, decoration: deco('Supplier GSTIN (optional)')),
              if (_units.any((u) => u.barcode != null)) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _scan,
                  focusNode: _scanFocus,
                  onSubmitted: _onScan,
                  decoration: deco('Scan a barcode').copyWith(prefixIcon: const Icon(Icons.qr_code_scanner)),
                ),
              ],
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _itc,
                onChanged: (v) => setState(() => _itc = v ?? true),
                title: const Text('GST can be claimed back (input credit)'),
                subtitle: const Text('If not, GST counts in the cost of the goods'),
              ),
              for (final (i, l) in _lines.indexed)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(children: [
                      Row(children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: l.unit?.subItemId,
                            isExpanded: true,
                            decoration: deco('Product'),
                            items: [for (final u in _units) DropdownMenuItem(value: u.subItemId, child: Text(u.label, overflow: TextOverflow.ellipsis))],
                            onChanged: (v) => setState(() => l.unit = _units.firstWhere((u) => u.subItemId == v)),
                          ),
                        ),
                        if (_lines.length > 1)
                          IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.removeAt(i))),
                      ]),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(child: TextField(controller: l.boxes, keyboardType: TextInputType.number, inputFormatters: digits, onChanged: (_) => setState(() {}), decoration: deco(l.qpb > 0 ? 'Boxes' : 'Qty'))),
                        if (l.qpb > 0) ...[
                          const SizedBox(width: 6),
                          Expanded(child: TextField(controller: l.pieces, keyboardType: TextInputType.number, inputFormatters: digits, onChanged: (_) => setState(() {}), decoration: deco('Pieces'))),
                        ],
                        const SizedBox(width: 6),
                        Expanded(child: TextField(controller: l.free, keyboardType: TextInputType.number, inputFormatters: digits, decoration: deco('Free pcs'))),
                      ]),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(child: TextField(controller: l.rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: money, onChanged: (_) => setState(() {}), decoration: deco(l.qpb > 0 ? 'Rate/box' : 'Rate'))),
                        const SizedBox(width: 6),
                        Expanded(child: TextField(controller: l.disc, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: money, onChanged: (_) => setState(() {}), decoration: deco('Disc %'))),
                        const SizedBox(width: 6),
                        DropdownButton<double?>(
                          value: l.taxRate,
                          hint: const Text('GST'),
                          items: [
                            const DropdownMenuItem<double?>(value: null, child: Text('No GST')),
                            for (final r in gstRates) DropdownMenuItem<double?>(value: r.toDouble(), child: Text('$r%')),
                          ],
                          onChanged: (v) => setState(() => l.taxRate = v),
                        ),
                      ]),
                      if (batches) ...[
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(child: TextField(controller: l.batch, maxLength: 30, decoration: deco('Batch no.').copyWith(counterText: ''))),
                          const SizedBox(width: 6),
                          TextButton.icon(
                            icon: const Icon(Icons.event_busy, size: 18),
                            label: Text(l.expiry ?? 'Expiry'),
                            onPressed: () => _pickDate((d) => l.expiry = d, initial: l.expiry, future: true),
                          ),
                        ]),
                      ],
                      if (p != null && i < p.lines.length)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(_money(toRupees(p.lines[i].total)), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                    ]),
                  ),
                ),
              TextButton.icon(
                onPressed: () => setState(() => _lines.add(_LineDraft())),
                icon: const Icon(Icons.add),
                label: const Text('Add product'),
              ),
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _payment,
                    decoration: deco('Payment'),
                    items: const [
                      DropdownMenuItem(value: 'unpaid', child: Text('Unpaid')),
                      DropdownMenuItem(value: 'partial', child: Text('Part paid')),
                      DropdownMenuItem(value: 'paid', child: Text('Paid')),
                    ],
                    onChanged: (v) => setState(() => _payment = v ?? 'unpaid'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _paid,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: money,
                    decoration: deco('Paid ₹'),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              TextField(controller: _notes, maxLength: 500, decoration: deco('Notes (optional)')),
              if (p != null) ...[
                _total('Taxable', p.taxable),
                _total('GST', p.tax),
                _total('Total', p.total, bold: true),
              ],
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kOrange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(_saving ? 'Saving…' : 'Save purchase'),
              ),
            ]),
    );
  }

  Widget _total(String label, int paise, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))),
          Text(_money(toRupees(paise)), style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, fontSize: bold ? 16 : 14)),
        ]),
      );
}
