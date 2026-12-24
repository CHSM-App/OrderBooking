import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';

const _kOrange = Color(0xFFE8720C);

/// Admin: price lists. A list is an optional % on every unit's price plus
/// fixed prices for chosen units; a shop is given a list on its edit screen.
class PriceListsScreen extends ConsumerStatefulWidget {
  const PriceListsScreen({super.key});

  @override
  ConsumerState<PriceListsScreen> createState() => _PriceListsScreenState();
}

class _PriceListsScreenState extends ConsumerState<PriceListsScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(priceListProvider.notifier).load();
      ref.read(productViewModelProvider.notifier).fetchProductList(ref.read(adminloginViewModelProvider).companyId ?? '');
    });
  }

  Future<void> _delete(PriceList l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${l.name}"?'),
        content: const Text('Its shops go back to the normal unit prices.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(priceListProvider.notifier).delete(l.priceListId!);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    }
  }

  void _open([PriceList? l]) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => PriceListEditScreen(initial: l)));

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(priceListProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Price lists'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _open,
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New list'),
      ),
      body: lists.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('No price lists yet. A list gives chosen shops their own prices, for example wholesale.',
                    textAlign: TextAlign.center),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              itemCount: lists.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final l = lists[i];
                final adj = l.adjustPct;
                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text([
                      if (adj != null) '${adj > 0 ? '+' : ''}${adj.toStringAsFixed(adj % 1 == 0 ? 0 : 2)}% on unit prices',
                      '${l.items.length} fixed price${l.items.length == 1 ? '' : 's'}',
                    ].join(' · ')),
                    onTap: () => _open(l),
                    trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _delete(l)),
                  ),
                );
              },
            ),
    );
  }
}

/// Add or edit one list: name, % adjustment, and fixed prices per unit.
class PriceListEditScreen extends ConsumerStatefulWidget {
  final PriceList? initial;
  const PriceListEditScreen({super.key, this.initial});

  @override
  ConsumerState<PriceListEditScreen> createState() => _PriceListEditScreenState();
}

class _PriceListEditScreenState extends ConsumerState<PriceListEditScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _adjust = TextEditingController(
      text: widget.initial?.adjustPct == null ? '' : widget.initial!.adjustPct!.toString());
  final Map<int, TextEditingController> _fixed = {};
  bool _saving = false;

  TextEditingController _fixedFor(int subItemId) => _fixed.putIfAbsent(subItemId, () {
        final p = widget.initial?.items.where((i) => i.subItemId == subItemId).firstOrNull?.price;
        return TextEditingController(text: p?.toStringAsFixed(2) ?? '');
      });

  @override
  void dispose() {
    _name.dispose();
    _adjust.dispose();
    for (final c in _fixed.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final list = PriceList(
      priceListId: widget.initial?.priceListId,
      name: _name.text.trim(),
      adjustPct: double.tryParse(_adjust.text.trim()),
      items: [
        for (final e in _fixed.entries)
          if (double.tryParse(e.value.text.trim()) != null)
            PriceListItem(subItemId: e.key, price: double.parse(e.value.text.trim())),
      ],
    );
    setState(() => _saving = true);
    try {
      await ref.read(priceListProvider.notifier).save(list);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productViewModelProvider).productList?.valueOrNull ?? const [];
    final adjust = double.tryParse(_adjust.text.trim());
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? 'New price list' : 'Edit price list'),
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Name (e.g. Wholesale)', border: OutlineInputBorder(), counterText: ''),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Name is required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _adjust,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^-?\d*\.?\d{0,2}'))],
              decoration: const InputDecoration(
                labelText: '% on unit prices (e.g. -5 for 5% less)',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return null;
                final n = double.tryParse(t);
                return n == null || n < -90 || n > 500 ? 'Between -90 and 500' : null;
              },
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 20, 4, 4),
              child: Text('Fixed prices', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text('Leave empty to use the unit price with the % above (shown in grey).',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ),
            for (final p in products)
              for (final u in p.subtypes)
                if (u.subItemId != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(child: Text('${p.productName} · ${u.label}', style: const TextStyle(fontSize: 13))),
                      SizedBox(
                        width: 110,
                        child: TextFormField(
                          controller: _fixedFor(u.subItemId!),
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: decimal,
                          textAlign: TextAlign.right,
                          decoration: InputDecoration(
                            isDense: true,
                            prefixText: '₹ ',
                            hintText: listPrice(u.price, adjust, null)?.toStringAsFixed(2) ?? '—',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ]),
                  ),
          ],
        ),
      ),
    );
  }
}
