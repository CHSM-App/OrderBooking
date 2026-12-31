import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';

const _kOrange = Color(0xFFE8720C);

class _LineDraft {
  bool include = true;
  final TextEditingController boxes;
  final TextEditingController pieces;
  _LineDraft(int quantity, int loose)
      : boxes = TextEditingController(text: '$quantity'),
        pieces = TextEditingController(text: loose == 0 ? '' : '$loose');
}

class _ChargeDraft {
  final name = TextEditingController();
  final amount = TextEditingController();
  double? taxRate;
}

/// Admin: review an order before invoicing it. Quantities can only go down
/// (short supply) and lines can be left out; the server re-prices with the
/// order's own discounts. Opens the new invoice.
Future<void> showCreateInvoiceSheet(BuildContext context, Order order) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CreateInvoiceSheet(order: order),
  );
}

class _CreateInvoiceSheet extends ConsumerStatefulWidget {
  final Order order;
  const _CreateInvoiceSheet({required this.order});

  @override
  ConsumerState<_CreateInvoiceSheet> createState() => _CreateInvoiceSheetState();
}

class _CreateInvoiceSheetState extends ConsumerState<_CreateInvoiceSheet> {
  late final _lines = [for (final i in widget.order.items) _LineDraft(i.quantity, i.looseQty)];
  final _charges = <_ChargeDraft>[];
  String? _supplyType; // null = the server decides (B2B when the shop has a GSTIN)
  bool _saving = false;

  // Partial invoicing needs the server's line ids (an order cached offline may lack them).
  bool get _canEditLines => widget.order.items.every((i) => i.orderItemId != null);

  Future<void> _create() async {
    final body = <String, dynamic>{'order_id': widget.order.serverOrderId};
    if (_canEditLines) {
      final lines = [
        for (var i = 0; i < _lines.length; i++)
          if (_lines[i].include)
            {
              'order_item_id': widget.order.items[i].orderItemId,
              'quantity': int.tryParse(_lines[i].boxes.text.trim()) ?? 0,
              'loose_qty': int.tryParse(_lines[i].pieces.text.trim()) ?? 0,
            },
      ];
      if (lines.isEmpty) {
        _snack('Include at least one line.');
        return;
      }
      body['lines'] = lines;
    }
    if (_supplyType != null) body['supply_type'] = _supplyType;
    final charges = [
      for (final c in _charges)
        if (c.name.text.trim().isNotEmpty && (double.tryParse(c.amount.text.trim()) ?? 0) > 0)
          {'name': c.name.text.trim(), 'amount': double.parse(c.amount.text.trim()), 'tax_rate': c.taxRate},
    ];
    if (charges.isNotEmpty) body['charges'] = charges;

    setState(() => _saving = true);
    try {
      final id = await ref.read(invoiceProvider.notifier).createFromOrder(body);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop();
      nav.push(MaterialPageRoute(builder: (_) => InvoiceDetailScreen(invoiceId: id)));
    } catch (e) {
      _snack(errorMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: Colors.red));

  @override
  Widget build(BuildContext context) {
    final gst = ref.watch(settingsProvider).gstEnabled;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(16), children: [
          const Text('Create invoice', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(widget.order.shopNamep ?? '', style: const TextStyle(color: Colors.black54)),
          if (!_canEditLines)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Refresh the order list to change quantities; it will be invoiced in full.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          const SizedBox(height: 12),
          for (var i = 0; i < widget.order.items.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 12, 8),
                child: Column(children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _lines[i].include,
                    onChanged: _canEditLines ? (v) => setState(() => _lines[i].include = v ?? true) : null,
                    title: Text(widget.order.items[i].productName ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('Ordered ${widget.order.items[i].quantityLabel}'),
                  ),
                  if (_lines[i].include && _canEditLines)
                    Row(children: [
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _lines[i].boxes,
                          keyboardType: TextInputType.number,
                          inputFormatters: digits,
                          // A tap selects the value, so typing replaces it.
                          onTap: () => _lines[i].boxes.selection =
                              TextSelection(baseOffset: 0, extentOffset: _lines[i].boxes.text.length),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: (widget.order.items[i].qtyPerBox ?? 0) > 0 ? 'Boxes' : 'Quantity',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      if ((widget.order.items[i].qtyPerBox ?? 0) > 0) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _lines[i].pieces,
                            keyboardType: TextInputType.number,
                            inputFormatters: digits,
                            onTap: () => _lines[i].pieces.selection =
                                TextSelection(baseOffset: 0, extentOffset: _lines[i].pieces.text.length),
                            decoration: const InputDecoration(isDense: true, labelText: 'Pieces', border: OutlineInputBorder()),
                          ),
                        ),
                      ],
                    ]),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          const Text('Bill type', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: null, label: Text('Auto')),
              ButtonSegment(value: 'B2B', label: Text('B2B')),
              ButtonSegment(value: 'B2C', label: Text('B2C')),
            ],
            selected: {_supplyType},
            onSelectionChanged: (v) => setState(() => _supplyType = v.first),
          ),
          const SizedBox(height: 16),
          Row(children: [
            const Expanded(child: Text('Charges (freight, loading)', style: TextStyle(fontWeight: FontWeight.w600))),
            TextButton.icon(
              onPressed: () => setState(() => _charges.add(_ChargeDraft())),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ]),
          for (final c in _charges)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: c.name,
                    decoration: const InputDecoration(isDense: true, labelText: 'Name', border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: c.amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(isDense: true, labelText: '₹', border: OutlineInputBorder()),
                  ),
                ),
                if (gst) ...[
                  const SizedBox(width: 8),
                  DropdownButton<double?>(
                    value: c.taxRate,
                    hint: const Text('GST'),
                    items: [
                      const DropdownMenuItem<double?>(value: null, child: Text('No GST')),
                      for (final r in gstRates) DropdownMenuItem<double?>(value: r.toDouble(), child: Text('$r%')),
                    ],
                    onChanged: (v) => setState(() => c.taxRate = v),
                  ),
                ],
              ]),
            ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _saving ? null : _create,
            style: ElevatedButton.styleFrom(
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: Text(_saving ? 'Creating…' : 'Create invoice'),
          ),
        ]),
      ),
    );
  }
}
