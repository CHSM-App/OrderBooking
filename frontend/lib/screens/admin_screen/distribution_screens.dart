import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/schemes.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/domain/models/employee.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/employee_screen/order_details.dart';

// Distribution features (FEATURE_PLAN Phase 9): order approvals, trade
// schemes, beats, targets and their reports, and the SO's home cards.

const _kOrange = Color(0xFFE8720C);
String _rs(num v) => '₹${v.toStringAsFixed(2)}';
String _today() => DateTime.now().toIso8601String().substring(0, 10);

AppBar _bar(String title, {List<Widget>? actions}) =>
    AppBar(title: Text(title), backgroundColor: _kOrange, foregroundColor: Colors.white, actions: actions);

void _say(BuildContext context, String text, {bool bad = false}) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: bad ? Colors.red : null));

String _companyId(WidgetRef ref) => ref.read(adminloginViewModelProvider).companyId ?? '';

/// Approve or reject a waiting order (asks for a note). True when done.
Future<bool> decideOrder(BuildContext context, WidgetRef ref, int orderId, {required bool approve}) async {
  final note = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(approve ? 'Approve the order?' : 'Reject the order?'),
      content: TextField(
        controller: note,
        maxLength: 190,
        decoration: InputDecoration(labelText: approve ? 'Note (optional)' : 'Reason (the SO sees it)'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
        TextButton(
          onPressed: () => Navigator.pop(d, true),
          child: Text(approve ? 'Approve' : 'Reject', style: TextStyle(color: approve ? Colors.green : Colors.red)),
        ),
      ],
    ),
  );
  final text = note.text.trim();
  note.dispose();
  if (ok != true || !context.mounted) return false;
  try {
    final api = ref.read(apiServiceProvider);
    if (approve) {
      await api.approveOrder(orderId, {if (text.isNotEmpty) 'note': text});
    } else {
      await api.rejectOrder(orderId, {if (text.isNotEmpty) 'reason': text});
    }
    await ref.read(ordersViewModelProvider.notifier).getOrderList(_companyId(ref), useCacheFirst: false);
    if (context.mounted) _say(context, approve ? 'Order approved.' : 'Order rejected.');
    return true;
  } catch (e) {
    if (context.mounted) _say(context, errorMessage(e), bad: true);
    return false;
  }
}

// ── Approvals ────────────────────────────────────────────────────────────────

class ApprovalsScreen extends ConsumerStatefulWidget {
  const ApprovalsScreen({super.key});

  @override
  ConsumerState<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends ConsumerState<ApprovalsScreen> {
  // Its own list: the admin orders list holds only its loaded pages.
  late Future<List<Order>> _pending = _fetch();
  Future<List<Order>> _fetch() => ref.read(ordersViewModelProvider.notifier).pendingApprovals(_companyId(ref));

  Future<void> _decide(Order o, {required bool approve}) async {
    if (await decideOrder(context, ref, o.serverOrderId!, approve: approve) && mounted) {
      setState(() => _pending = _fetch());
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Order>>(
      future: _pending,
      builder: (context, snap) => Scaffold(
        backgroundColor: Colors.grey[50],
        appBar: _bar('Orders to approve'),
        body: _list(snap),
      ),
    );
  }

  Widget _list(AsyncSnapshot<List<Order>> snap) {
    if (snap.hasError) {
      return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!), textAlign: TextAlign.center)));
    }
    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
    final orders = snap.data!;
    return orders.isEmpty
          ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Nothing waiting.', textAlign: TextAlign.center)))
          : ListView(padding: const EdgeInsets.all(12), children: [
              for (final o in orders)
                Card(
                  child: ListTile(
                    title: Text('${o.shopNamep ?? ''} · ${_rs(o.totalPrice)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([o.empName, o.approvalReason].whereType<String>().join(' · ')),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailsPage(order: o, orderNumber: o.serverOrderId ?? 0)))
                        .then((_) { if (mounted) setState(() => _pending = _fetch()); }), // decided there
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Reject',
                        icon: const Icon(Icons.block, color: Colors.red),
                        onPressed: () => _decide(o, approve: false),
                      ),
                      IconButton(
                        tooltip: 'Approve',
                        icon: const Icon(Icons.check_circle, color: Colors.green),
                        onPressed: () => _decide(o, approve: true),
                      ),
                    ]),
                  ),
                ),
            ]);
  }
}

// ── Trade schemes ────────────────────────────────────────────────────────────

const _kinds = {
  'free': 'Buy X, get Y free',
  'qty_pct': '% off by quantity',
  'per_box': '₹ off each box',
  'value_pct': '% off the order by value',
};

class SchemesScreen extends ConsumerStatefulWidget {
  const SchemesScreen({super.key});

  @override
  ConsumerState<SchemesScreen> createState() => _SchemesScreenState();
}

class _SchemesScreenState extends ConsumerState<SchemesScreen> {
  late Future<List<dynamic>> _rows = _load();
  Future<List<dynamic>> _load() async => (await ref.read(apiServiceProvider).getSchemes()) as List;
  void _reload() => setState(() { _rows = _load(); });

  String _what(Map s) {
    final unit = s['available_unit'] == null ? '' : ' ${s['available_unit']} ${s['measuring_unit'] ?? ''}';
    final item = s['product_name'] == null ? 'the order' : '${s['product_name']}$unit';
    final slabs = [for (final x in (s['slabs'] as List? ?? const [])) '${x['min']}+ → ${x['pct']}%'].join(', ');
    return switch (s['kind']) {
      'free' => 'Buy ${s['buy_qty']} of $item, get ${s['free_qty']} ${s['free_product_name'] ?? 'of the same'} free',
      'qty_pct' => '$item: $slabs',
      'per_box' => '$item: ₹${s['amount']} off each box',
      _ => 'Order value: $slabs',
    };
  }

  Future<void> _edit([Map? s]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _SchemeEditor(scheme: s)));
    if (saved == true) {
      _reload();
      ref.read(schemeBookProvider.notifier).load(); // this phone's copy for the order form
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: _bar('Trade schemes'),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Scheme'),
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _rows,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final rows = snap.data!.cast<Map>();
          if (rows.isEmpty) {
            return const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('No schemes yet. The order form and invoices apply them on their own.', textAlign: TextAlign.center)));
          }
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
            for (final s in rows)
              Card(
                child: ListTile(
                  onTap: () => _edit(s),
                  title: Text('${s['name']}', style: TextStyle(fontWeight: FontWeight.w700, color: s['is_active'] == true ? null : Colors.black38)),
                  subtitle: Text([
                    _what(s),
                    '${s['starts_on']}${s['ends_on'] == null ? ' onwards' : ' to ${s['ends_on']}'}',
                    if (s['region_name'] != null) '${s['region_name']}',
                    if (s['outlet_type'] != null) s['outlet_type'] == 2 ? 'Distributors' : 'Shops',
                    if (s['is_active'] != true) 'Off',
                  ].join(' · ')),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class _Slab {
  final min = TextEditingController(), pct = TextEditingController();
}

class _SchemeEditor extends ConsumerStatefulWidget {
  final Map? scheme;
  const _SchemeEditor({this.scheme});

  @override
  ConsumerState<_SchemeEditor> createState() => _SchemeEditorState();
}

class _SchemeEditorState extends ConsumerState<_SchemeEditor> {
  final _name = TextEditingController(), _buy = TextEditingController(), _free = TextEditingController(), _amount = TextEditingController();
  String _kind = 'free';
  int? _productId, _subItemId, _freeSubItemId, _regionId, _outletType;
  late String _from = _today();
  String? _to;
  bool _active = true, _saving = false;
  final List<_Slab> _slabs = [_Slab()];

  @override
  void initState() {
    super.initState();
    final s = widget.scheme;
    if (s != null) {
      _name.text = '${s['name']}';
      _kind = '${s['kind']}';
      _productId = s['product_id'] as int?;
      _subItemId = s['sub_item_id'] as int?;
      _freeSubItemId = s['free_sub_item_id'] as int?;
      _regionId = s['region_id'] as int?;
      _outletType = s['outlet_type'] as int?;
      _buy.text = '${s['buy_qty'] ?? ''}';
      _free.text = '${s['free_qty'] ?? ''}';
      _amount.text = '${s['amount'] ?? ''}';
      _from = '${s['starts_on']}';
      _to = s['ends_on'] as String?;
      _active = s['is_active'] == true;
      final slabs = (s['slabs'] as List? ?? const []);
      if (slabs.isNotEmpty) {
        _slabs.clear();
        for (final x in slabs) {
          _slabs.add(_Slab()
            ..min.text = '${x['min']}'
            ..pct.text = '${x['pct']}');
        }
      }
    }
    Future.microtask(() {
      ref.read(productViewModelProvider.notifier).fetchProductList(_companyId(ref));
      ref.read(regionofflineViewModelProvider.notifier).fetchRegionList(_companyId(ref));
    });
  }

  List<(int, String)> _units(List<Product> products) => [
        for (final p in products)
          for (final u in p.subtypes)
            if (u.subItemId != null) (u.subItemId!, '${p.productName ?? ''} · ${u.label}'),
      ];

  Future<void> _pickDate(bool start) async {
    final init = DateTime.tryParse(start ? _from : (_to ?? _from)) ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(2024), lastDate: DateTime(2035));
    if (d != null) setState(() => start ? _from = d.toIso8601String().substring(0, 10) : _to = d.toIso8601String().substring(0, 10));
  }

  Future<void> _save() async {
    final s = widget.scheme;
    final body = <String, dynamic>{
      'scheme_id': ?s?['scheme_id'],
      'name': _name.text.trim(),
      'kind': _kind,
      'starts_on': _from,
      'ends_on': _to,
      'is_active': _active,
      'region_id': _regionId,
      'outlet_type': _outletType,
      if (_kind != 'value_pct') ...{'sub_item_id': _subItemId, 'product_id': _subItemId == null ? _productId : null},
      if (_kind == 'free') ...{'buy_qty': int.tryParse(_buy.text), 'free_qty': int.tryParse(_free.text), 'free_sub_item_id': _freeSubItemId},
      if (_kind == 'per_box') 'amount': num.tryParse(_amount.text),
      if (_kind == 'qty_pct' || _kind == 'value_pct')
        'slabs': [
          for (final x in _slabs)
            if (num.tryParse(x.min.text) != null && num.tryParse(x.pct.text) != null) {'min': num.parse(x.min.text), 'pct': num.parse(x.pct.text)},
        ],
    };
    setState(() => _saving = true);
    try {
      await ref.read(apiServiceProvider).saveScheme(body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _say(context, errorMessage(e), bad: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productViewModelProvider).productList?.value ?? const <Product>[];
    final regions = ref.watch(regionofflineViewModelProvider).regionList.value ?? const [];
    final units = _units(products);
    final pctKind = _kind == 'qty_pct' || _kind == 'value_pct';
    return Scaffold(
      appBar: _bar(widget.scheme == null ? 'New scheme' : 'Edit scheme', actions: [
        if (widget.scheme != null && widget.scheme!['is_active'] == true)
          TextButton(
            onPressed: () async {
              try {
                await ref.read(apiServiceProvider).deleteScheme(widget.scheme!['scheme_id'] as int);
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                if (context.mounted) _say(context, errorMessage(e), bad: true);
              }
            },
            child: const Text('Switch off', style: TextStyle(color: Colors.white)),
          ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _name, maxLength: 80, decoration: const InputDecoration(labelText: 'Name (the SO and shop see it)')),
        DropdownButtonFormField<String>(
          initialValue: _kind,
          decoration: const InputDecoration(labelText: 'Kind'),
          items: [for (final e in _kinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => _kind = v!),
        ),
        if (_kind != 'value_pct')
          DropdownButtonFormField<int>(
            initialValue: units.any((u) => u.$1 == _subItemId) ? _subItemId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: _kind == 'free' ? 'Unit bought' : 'Unit'),
            items: [for (final u in units) DropdownMenuItem(value: u.$1, child: Text(u.$2, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _subItemId = v),
          ),
        if (_kind == 'free') ...[
          Row(children: [
            Expanded(child: TextField(controller: _buy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'For every (boxes)'))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _free, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Free (boxes)'))),
          ]),
          DropdownButtonFormField<int?>(
            initialValue: units.any((u) => u.$1 == _freeSubItemId) ? _freeSubItemId : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Free unit'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('The same unit')),
              for (final u in units) DropdownMenuItem<int?>(value: u.$1, child: Text(u.$2, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _freeSubItemId = v),
          ),
        ],
        if (_kind == 'per_box')
          TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: '₹ off each full box')),
        if (pctKind) ...[
          const SizedBox(height: 12),
          Text(_kind == 'qty_pct' ? 'Slabs: boxes ordered → % off' : 'Slabs: order value (₹) → % off', style: const TextStyle(fontWeight: FontWeight.w600)),
          for (final x in _slabs)
            Row(children: [
              Expanded(child: TextField(controller: x.min, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: _kind == 'qty_pct' ? 'From boxes' : 'From ₹'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: x.pct, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: '% off'))),
              IconButton(onPressed: _slabs.length > 1 ? () => setState(() => _slabs.remove(x)) : null, icon: const Icon(Icons.remove_circle_outline)),
            ]),
          if (_slabs.length < 10) TextButton.icon(onPressed: () => setState(() => _slabs.add(_Slab())), icon: const Icon(Icons.add), label: const Text('Slab')),
        ],
        DropdownButtonFormField<int?>(
          initialValue: _regionId,
          decoration: const InputDecoration(labelText: 'Region'),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('All regions')),
            for (final r in regions) DropdownMenuItem<int?>(value: r.regionId, child: Text(r.regionName ?? '')),
          ],
          onChanged: (v) => setState(() => _regionId = v),
        ),
        DropdownButtonFormField<int?>(
          initialValue: _outletType,
          decoration: const InputDecoration(labelText: 'Outlets'),
          items: const [
            DropdownMenuItem<int?>(value: null, child: Text('Shops and distributors')),
            DropdownMenuItem<int?>(value: 1, child: Text('Shops only')),
            DropdownMenuItem<int?>(value: 2, child: Text('Distributors only')),
          ],
          onChanged: (v) => setState(() => _outletType = v),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => _pickDate(true), child: Text('From $_from'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: () => _pickDate(false), child: Text(_to == null ? 'No end date' : 'To $_to'))),
          if (_to != null) IconButton(onPressed: () => setState(() => _to = null), icon: const Icon(Icons.clear)),
        ]),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('On'), value: _active, onChanged: (v) => setState(() => _active = v)),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _kOrange, padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ]),
    );
  }
}

// ── Beats ────────────────────────────────────────────────────────────────────

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
String _dayNames(int mask) => mask == 127 ? 'Every day' : [for (var i = 0; i < 7; i++) if (mask & (1 << i) != 0) _days[i]].join(', ');

class BeatsScreen extends ConsumerStatefulWidget {
  const BeatsScreen({super.key});

  @override
  ConsumerState<BeatsScreen> createState() => _BeatsScreenState();
}

class _BeatsScreenState extends ConsumerState<BeatsScreen> {
  late Future<List<dynamic>> _rows = _load();
  Future<List<dynamic>> _load() async => (await ref.read(apiServiceProvider).getBeats()) as List;
  void _reload() => setState(() { _rows = _load(); });

  Future<void> _edit([Map? b]) async {
    if (await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _BeatEditor(beat: b))) == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: _bar('Beats', actions: [
        IconButton(
          tooltip: 'Beat report',
          icon: const Icon(Icons.fact_check_outlined),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BeatReportScreen())),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Beat'),
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _rows,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final rows = snap.data!.cast<Map>();
          if (rows.isEmpty) {
            return const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('No beats yet. A beat is a round of shops an SO visits on set days.', textAlign: TextAlign.center)));
          }
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
            for (final b in rows)
              Card(
                child: ListTile(
                  onTap: () => _edit(b),
                  title: Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text([
                    b['emp_name'] ?? 'Not assigned',
                    _dayNames(b['weekdays'] as int),
                    '${(b['shops'] as List).length} shops',
                    if (b['is_active'] != true) 'Off',
                  ].join(' · ')),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class _BeatEditor extends ConsumerStatefulWidget {
  final Map? beat;
  const _BeatEditor({this.beat});

  @override
  ConsumerState<_BeatEditor> createState() => _BeatEditorState();
}

class _BeatEditorState extends ConsumerState<_BeatEditor> {
  final _name = TextEditingController();
  int? _empId;
  int _weekdays = 0;
  bool _active = true, _saving = false;
  final List<(int, String)> _shops = [];

  @override
  void initState() {
    super.initState();
    final b = widget.beat;
    if (b != null) {
      _name.text = '${b['name']}';
      _empId = b['employee_id'] as int?;
      _weekdays = b['weekdays'] as int;
      _active = b['is_active'] == true;
      for (final s in (b['shops'] as List).cast<Map>()) {
        _shops.add((s['shop_id'] as int, '${s['shop_name']}'));
      }
    }
    Future.microtask(() {
      ref.read(shopViewModelProvider.notifier).getShopList(_companyId(ref));
      ref.read(employeeloginViewModelProvider.notifier).getEmployeeList(_companyId(ref));
    });
  }

  Future<void> _addShops(List<ShopDetails> all, EmployeeLogin? emp) async {
    // An SO's beat has shops of their region; an ASM's, distributors.
    final type = emp?.roleId == 3 ? 2 : 1;
    final pickable = all.where((s) => (s.shopId ?? 0) > 0 && (s.type ?? 1) == type &&
        (emp?.regionId == null || s.regionId == emp!.regionId) && !_shops.any((x) => x.$1 == s.shopId)).toList();
    final chosen = <int>{};
    await showDialog<void>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Add shops'),
          content: SizedBox(
            width: double.maxFinite,
            child: pickable.isEmpty
                ? const Text('No more shops in this region.')
                : ListView(shrinkWrap: true, children: [
                    for (final s in pickable)
                      CheckboxListTile(
                        value: chosen.contains(s.shopId),
                        title: Text(s.shopName ?? ''),
                        subtitle: s.address == null ? null : Text(s.address!, maxLines: 1),
                        onChanged: (v) => set(() => v == true ? chosen.add(s.shopId!) : chosen.remove(s.shopId)),
                      ),
                  ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Done'))],
        ),
      ),
    );
    setState(() {
      for (final s in pickable) {
        if (chosen.contains(s.shopId)) _shops.add((s.shopId!, s.shopName ?? ''));
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiServiceProvider).saveBeat({
        'beat_id': ?widget.beat?['beat_id'],
        'name': _name.text.trim(),
        'employee_id': _empId,
        'weekdays': _weekdays,
        'shop_ids': [for (final s in _shops) s.$1],
        'is_active': _active,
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
        .where((e) => e.activeStatus == 0 && (e.roleId == 2 || e.roleId == 3) && e.empId != null)
        .toList();
    final emp = staff.where((e) => e.empId == _empId).firstOrNull;
    final shops = ref.watch(shopViewModelProvider).shopList?.value ?? const <ShopDetails>[];
    return Scaffold(
      appBar: _bar(widget.beat == null ? 'New beat' : 'Edit beat', actions: [
        if (widget.beat != null)
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              try {
                await ref.read(apiServiceProvider).deleteBeat(widget.beat!['beat_id'] as int);
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                if (context.mounted) _say(context, errorMessage(e), bad: true);
              }
            },
          ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: 'Name (e.g. Market road, Monday)')),
        DropdownButtonFormField<int?>(
          initialValue: staff.any((e) => e.empId == _empId) ? _empId : null,
          decoration: const InputDecoration(labelText: 'Who walks it'),
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('Not assigned')),
            for (final e in staff) DropdownMenuItem<int?>(value: e.empId, child: Text('${e.empName ?? ''}${e.roleId == 3 ? ' (ASM)' : ''}')),
          ],
          onChanged: (v) => setState(() => _empId = v),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 6, children: [
          for (var i = 0; i < 7; i++)
            FilterChip(
              label: Text(_days[i]),
              selected: _weekdays & (1 << i) != 0,
              onSelected: (v) => setState(() => _weekdays = v ? _weekdays | (1 << i) : _weekdays & ~(1 << i)),
            ),
        ]),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('On'), value: _active, onChanged: (v) => setState(() => _active = v)),
        Row(children: [
          Expanded(child: Text('Shops in visiting order (${_shops.length})', style: const TextStyle(fontWeight: FontWeight.w600))),
          TextButton.icon(onPressed: () => _addShops(shops, emp), icon: const Icon(Icons.add), label: const Text('Add')),
        ]),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          onReorder: (a, b) => setState(() {
            final s = _shops.removeAt(a);
            _shops.insert(b > a ? b - 1 : b, s);
          }),
          children: [
            for (final (i, s) in _shops.indexed)
              ListTile(
                key: ValueKey(s.$1),
                dense: true,
                leading: CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 11))),
                title: Text(s.$2),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _shops.remove(s))),
              ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _kOrange, padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ]),
    );
  }
}

// ── Reports: beats and distributors ──────────────────────────────────────────

class _RangeReport extends ConsumerStatefulWidget {
  final String title;
  final Future<dynamic> Function(WidgetRef ref, Map<String, dynamic> range) load;
  final Widget Function(Map data) body;
  const _RangeReport({required this.title, required this.load, required this.body});

  @override
  ConsumerState<_RangeReport> createState() => _RangeReportState();
}

class _RangeReportState extends ConsumerState<_RangeReport> {
  int _days = 7;
  late Future<dynamic> _data = _fetch();

  Future<dynamic> _fetch() {
    final to = DateTime.now();
    final from = to.subtract(Duration(days: _days - 1));
    return widget.load(ref, {'from': from.toIso8601String().substring(0, 10), 'to': to.toIso8601String().substring(0, 10)});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: _bar(widget.title),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('Today')),
              ButtonSegment(value: 7, label: Text('7 days')),
              ButtonSegment(value: 30, label: Text('30 days')),
            ],
            selected: {_days},
            onSelectionChanged: (s) => setState(() {
              _days = s.first;
              _data = _fetch();
            }),
          ),
        ),
        Expanded(
          child: FutureBuilder<dynamic>(
            future: _data,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(errorMessage(snap.error!))));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              return widget.body(snap.data as Map);
            },
          ),
        ),
      ]),
    );
  }
}

class BeatReportScreen extends StatelessWidget {
  const BeatReportScreen({super.key});

  @override
  Widget build(BuildContext context) => _RangeReport(
        title: 'Beat report',
        load: (ref, range) => ref.read(apiServiceProvider).getBeatReport(range),
        body: (d) {
          final rows = (d['rows'] as List).cast<Map>();
          if (rows.isEmpty) return const Center(child: Text('No beats planned in these days.'));
          return ListView(padding: const EdgeInsets.all(12), children: [
            for (final r in rows)
              Card(
                child: ListTile(
                  title: Text('${r['emp_name']} · ${r['date']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${r['beats']}\nPlanned ${r['planned']} · visited ${r['visited']} · ordered ${r['productive']}'
                      '${(r['off_plan_visits'] as int) > 0 ? ' · ${r['off_plan_visits']} visits off the plan' : ''}'),
                  isThreeLine: true,
                  trailing: Text('${r['planned'] == 0 ? 0 : ((r['productive'] as int) * 100 ~/ (r['planned'] as int))}%',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: _kOrange)),
                ),
              ),
          ]);
        },
      );
}

class DistributorReportScreen extends StatelessWidget {
  const DistributorReportScreen({super.key});

  @override
  Widget build(BuildContext context) => _RangeReport(
        title: 'Sales by distributor',
        load: (ref, range) => ref.read(apiServiceProvider).getDistributorReport(range),
        body: (d) {
          final rows = (d['rows'] as List).cast<Map>();
          if (rows.isEmpty) return const Center(child: Text('No sales in these days.'));
          return ListView(padding: const EdgeInsets.all(12), children: [
            Text('From ${d['source']}', style: const TextStyle(color: Colors.black54)),
            for (final r in rows)
              Card(
                child: ListTile(
                  title: Text(r['distributor_name'] ?? 'No distributor set', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${r['shops']} shops · ${r['docs']} ${d['source']}'),
                  trailing: Text(_rs(r['total'] as num), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
          ]);
        },
      );
}

// ── Targets ──────────────────────────────────────────────────────────────────

String _month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

Widget _progress(String label, num done, num? target, {String Function(num)? fmt}) {
  final f = fmt ?? (v) => '$v';
  final ratio = target == null || target == 0 ? null : (done / target).clamp(0, 1).toDouble();
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        Text(target == null ? f(done) : '${f(done)} / ${f(target)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ]),
      if (ratio != null) ...[
        const SizedBox(height: 4),
        LinearProgressIndicator(value: ratio, minHeight: 6, color: ratio >= 1 ? Colors.green : _kOrange, backgroundColor: Colors.black12),
      ],
    ]),
  );
}

class TargetsScreen extends ConsumerStatefulWidget {
  const TargetsScreen({super.key});

  @override
  ConsumerState<TargetsScreen> createState() => _TargetsScreenState();
}

class _TargetsScreenState extends ConsumerState<TargetsScreen> {
  DateTime _at = DateTime(DateTime.now().year, DateTime.now().month);
  late Future<dynamic> _data = _load();
  Future<dynamic> _load() => ref.read(apiServiceProvider).getTargets({'month': _month(_at)});
  void _go(int months) => setState(() {
        _at = DateTime(_at.year, _at.month + months);
        _data = _load();
      });

  Future<void> _edit(Map r) async {
    final value = TextEditingController(text: r['value_target'] == null ? '' : '${r['value_target']}');
    final outlets = TextEditingController(text: r['new_outlets_target'] == null ? '' : '${r['new_outlets_target']}');
    final products = ref.read(productViewModelProvider).productList?.value ?? const <Product>[];
    final pieces = {
      for (final p in (r['products'] as List).cast<Map>()) p['product_id'] as int: TextEditingController(text: '${p['pieces_target']}'),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('${r['emp_name']} · ${_month(_at)}'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              TextField(controller: value, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Sales target (₹)')),
              TextField(controller: outlets, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'New shops (count)')),
              const SizedBox(height: 8),
              const Text('Pieces per product (optional)', style: TextStyle(fontWeight: FontWeight.w600)),
              for (final e in pieces.entries)
                Row(children: [
                  Expanded(child: Text(products.where((p) => p.productId == e.key).firstOrNull?.productName ?? 'Product ${e.key}')),
                  SizedBox(width: 90, child: TextField(controller: e.value, keyboardType: TextInputType.number)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => set(() => pieces.remove(e.key))),
                ]),
              DropdownButton<int>(
                hint: const Text('Add a product'),
                isExpanded: true,
                items: [
                  for (final p in products)
                    if (p.productId != null && !pieces.containsKey(p.productId)) DropdownMenuItem(value: p.productId, child: Text(p.productName ?? '')),
                ],
                onChanged: (v) => set(() => pieces[v!] = TextEditingController()),
              ),
            ]),
          ),
          actions: [
            if (r['target_id'] != null)
              TextButton(
                onPressed: () async {
                  await ref.read(apiServiceProvider).deleteTarget(r['target_id'] as int);
                  if (d.mounted) Navigator.pop(d, true);
                },
                child: const Text('Remove', style: TextStyle(color: Colors.red)),
              ),
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
            TextButton(
              onPressed: () async {
                try {
                  await ref.read(apiServiceProvider).saveTarget({
                    'employee_id': r['employee_id'],
                    'month': _month(_at),
                    'value_target': num.tryParse(value.text),
                    'new_outlets_target': int.tryParse(outlets.text),
                    'products': [
                      for (final e in pieces.entries)
                        if ((int.tryParse(e.value.text) ?? 0) > 0) {'product_id': e.key, 'pieces_target': int.parse(e.value.text)},
                    ],
                  });
                  if (d.mounted) Navigator.pop(d, true);
                } catch (e) {
                  if (d.mounted) _say(d, errorMessage(e), bad: true);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) setState(() { _data = _load(); });
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(productViewModelProvider.notifier).fetchProductList(_companyId(ref)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: _bar('Targets'),
      body: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)),
          Text(_month(_at), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          IconButton(onPressed: () => _go(1), icon: const Icon(Icons.chevron_right)),
        ]),
        Expanded(
          child: FutureBuilder<dynamic>(
            future: _data,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final d = snap.data as Map;
              final rows = (d['rows'] as List).cast<Map>();
              if (rows.isEmpty) return const Center(child: Text('No field staff yet.'));
              return ListView(padding: const EdgeInsets.all(12), children: [
                Text('Achievement from ${d['source']}. Tap a person to set targets.', style: const TextStyle(color: Colors.black54)),
                for (final r in rows)
                  Card(
                    child: InkWell(
                      onTap: () => _edit(r),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['emp_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          _progress('Sales', r['value'] as num, r['value_target'] as num?, fmt: _rs),
                          if (r['new_outlets_target'] != null || (r['new_outlets'] as int) > 0)
                            _progress('New shops', r['new_outlets'] as num, r['new_outlets_target'] as num?),
                          for (final p in (r['products'] as List).cast<Map>())
                            _progress('${p['product_name']} (pcs)', p['pieces'] as num, p['pieces_target'] as num),
                        ]),
                      ),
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

// ── The SO's home cards ──────────────────────────────────────────────────────

/// Today's beat: the shops in order, ticked when visited / ordered.
class TodayBeatCard extends ConsumerStatefulWidget {
  const TodayBeatCard({super.key});

  @override
  ConsumerState<TodayBeatCard> createState() => _TodayBeatCardState();
}

class _TodayBeatCardState extends ConsumerState<TodayBeatCard> {
  late final Future<dynamic> _beats = ref.read(apiServiceProvider).getTodayBeats();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<dynamic>(
      future: _beats,
      builder: (_, snap) {
        final beats = (snap.data as List? ?? const []).cast<Map>();
        if (beats.isEmpty) return const SizedBox.shrink(); // offline, or no beat today
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final b in beats) ...[
                Row(children: [
                  const Icon(Icons.route_outlined, color: _kOrange),
                  const SizedBox(width: 8),
                  Expanded(child: Text("Today's beat: ${b['name']}", style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text('${(b['shops'] as List).where((s) => s['visited'] == true || s['ordered'] == true).length}/${(b['shops'] as List).length}'),
                ]),
                for (final s in (b['shops'] as List).cast<Map>())
                  Padding(
                    padding: const EdgeInsets.only(left: 32, top: 4),
                    child: Row(children: [
                      Icon(
                        s['ordered'] == true ? Icons.check_circle : s['visited'] == true ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        size: 16,
                        color: s['ordered'] == true ? Colors.green : s['visited'] == true ? _kOrange : Colors.black26,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${s['shop_name']}', style: const TextStyle(fontSize: 13))),
                    ]),
                  ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// This month's target and how far along it is.
class MyTargetCard extends ConsumerStatefulWidget {
  const MyTargetCard({super.key});

  @override
  ConsumerState<MyTargetCard> createState() => _MyTargetCardState();
}

class _MyTargetCardState extends ConsumerState<MyTargetCard> {
  late final Future<dynamic> _t = ref.read(apiServiceProvider).getMyTarget({});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<dynamic>(
      future: _t,
      builder: (_, snap) {
        final t = snap.data as Map?;
        if (t == null || t['target_id'] == null) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Target for ${t['month']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (t['value_target'] != null) _progress('Sales', t['value'] as num, t['value_target'] as num, fmt: _rs),
              if (t['new_outlets_target'] != null) _progress('New shops', t['new_outlets'] as num, t['new_outlets_target'] as num),
              for (final p in (t['products'] as List).cast<Map>())
                _progress('${p['product_name']} (pcs)', p['pieces'] as num, p['pieces_target'] as num),
            ]),
          ),
        );
      },
    );
  }
}
