import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/platform.dart';
import 'package:order_booking_app/widgets/delivery_date.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

// Taking payment: with an order, at delivery, or on the shop's account.
// Split over cash / UPI / card / cheque / bank / other; whatever is not paid
// stays on the shop's account as credit (as Billing Software's credit part).

/// One method of a payment.
class TenderDraft {
  String mode;
  final amount = TextEditingController();
  final reference = TextEditingController();
  String? chequeDate;
  TenderDraft([this.mode = 'cash']);

  /// What is paid now; a Credit row pays nothing.
  double get value => mode == 'credit' ? 0 : double.tryParse(amount.text.trim()) ?? 0;

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'amount': value,
        if (reference.text.trim().isNotEmpty) 'reference': reference.text.trim(),
        if (mode == 'cheque' && chequeDate != null) 'cheque_date': chequeDate,
      };

  void dispose() {
    amount.dispose();
    reference.dispose();
  }
}

double tendersTotal(List<TenderDraft> tenders) => tenders.fold(0, (s, t) => s + t.value);

/// How often this phone has used each mode: the Mode list shows the most used first.
abstract final class ModeUsage {
  static const _key = 'payment_mode_usage';
  static Map<String, int>? _counts;

  static Future<void> load() async {
    if (_counts != null) return;
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    _counts = raw == null ? {} : Map<String, int>.from(jsonDecode(raw) as Map);
  }

  /// Counts the modes of a saved payment, once each.
  static Future<void> record(Iterable<TenderDraft> tenders) async {
    await load();
    for (final m in {for (final t in tenders) if (t.mode == 'credit' || t.value > 0) t.mode}) {
      _counts![m] = (_counts![m] ?? 0) + 1;
    }
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(_counts));
  }

  /// [modes] most used first; ties keep their given order.
  static List<MapEntry<String, String>> sorted(Map<String, String> modes) {
    final order = modes.keys.toList();
    int used(String m) => _counts?[m] ?? 0;
    return modes.entries.toList()
      ..sort((a, b) {
        final c = used(b.key).compareTo(used(a.key));
        return c != 0 ? c : order.indexOf(a.key).compareTo(order.indexOf(b.key));
      });
  }
}

/// The methods of a payment, one row each, with "Split: add another mode".
/// Paying what is [due], a Credit row puts the rest on the shop's account;
/// with [advance] (a booked order) that row is the rest due on delivery.
class TenderEditor extends StatefulWidget {
  final List<TenderDraft> tenders;
  final double? due;
  final bool advance;
  final VoidCallback onChanged;
  const TenderEditor({super.key, required this.tenders, this.due, this.advance = false, required this.onChanged});

  @override
  State<TenderEditor> createState() => _TenderEditorState();
}

class _TenderEditorState extends State<TenderEditor> {
  @override
  void initState() {
    super.initState();
    ModeUsage.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  void _changed(VoidCallback f) {
    setState(f);
    widget.onChanged();
  }

  /// What is still unpaid of [TenderEditor.due].
  double get _rest {
    final r = (widget.due ?? 0) - tendersTotal(widget.tenders);
    return r > 0 ? r : 0;
  }

  /// A new paying method starts with what is still unpaid.
  void _fill(TenderDraft t) {
    if (widget.due != null && t.mode != 'credit' && t.amount.text.isEmpty && _rest > 0) {
      t.amount.text = _rest.toStringAsFixed(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final amountFormat = [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))];
    final tenders = widget.tenders;
    final hasCredit = tenders.any((t) => t.mode == 'credit');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final t in tenders)
        Card(
          // Keeps each row's dropdown state with its method when one is removed.
          key: ObjectKey(t),
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: t.mode,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Mode', isDense: true, border: OutlineInputBorder()),
                    items: [
                      for (final e in ModeUsage.sorted({
                        // One Credit row at most.
                        if (widget.due != null && (t.mode == 'credit' || !hasCredit)) 'credit': widget.advance ? 'Due on delivery' : 'Credit',
                        ...tenderModes,
                      }))
                        DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => _changed(() {
                      t.mode = v ?? 'cash';
                      if (t.mode == 'credit') t.amount.clear();
                      _fill(t);
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: t.mode == 'credit'
                      ? InputDecorator(
                          decoration: InputDecoration(
                              labelText: widget.advance ? 'Due on delivery ₹' : 'On credit ₹',
                              isDense: true,
                              border: const OutlineInputBorder()),
                          child: Text(_rest.toStringAsFixed(2)),
                        )
                      : TextField(
                          controller: t.amount,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: amountFormat,
                          onChanged: (_) => _changed(() {}),
                          decoration: const InputDecoration(labelText: 'Amount ₹', isDense: true, border: OutlineInputBorder()),
                        ),
                ),
                if (tenders.length > 1)
                  IconButton(
                    icon: const Icon(Icons.close),
                    // Not disposed here: its fields are still on screen this frame.
                    onPressed: () => _changed(() => tenders.remove(t)),
                  ),
              ]),
              if (t.mode != 'cash' && t.mode != 'credit') ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: t.reference,
                      maxLength: 40,
                      decoration: InputDecoration(
                        labelText: t.mode == 'cheque' ? 'Cheque no.' : t.mode == 'card' ? 'Card / approval no.' : 'Reference (UTR)',
                        isDense: true,
                        counterText: '',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  // The company's QR asking for this row's amount, once it has a UPI ID.
                  if (t.mode == 'upi')
                    Consumer(builder: (context, ref, _) {
                      final co = ref.watch(settingsProvider);
                      if ((co.upiId ?? '').isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: TextButton.icon(
                          icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                          label: const Text('Show QR'),
                          onPressed: t.value > 0 ? () => showUpiQr(context, co, amount: t.value) : null,
                        ),
                      );
                    }),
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
                        if (d != null) _changed(() => t.chequeDate = d.toIso8601String().substring(0, 10));
                      },
                    ),
                  ],
                ]),
              ],
            ]),
          ),
        ),
      if (tenders.length < 5)
        TextButton.icon(
          onPressed: () => _changed(() {
            final t = TenderDraft(widget.due != null && !hasCredit ? 'credit' : 'upi');
            _fill(t);
            tenders.add(t);
          }),
          icon: const Icon(Icons.add),
          label: const Text('Split: add another mode'),
        ),
    ]);
  }
}

/// How a shop pays an amount due, one row per method. Starts as one Credit
/// row (all on the shop's account); a Credit row takes whatever is not paid,
/// and without one the methods must add up to what is due.
class PaymentDraft extends ChangeNotifier {
  final tenders = [TenderDraft('credit')];

  /// What is paid now.
  double get total => tendersTotal(tenders);

  /// A method was edited.
  void changed() => notifyListeners();

  /// The tenders to send; none when it all goes on credit.
  List<Map<String, dynamic>> get json => [for (final t in tenders) if (t.value > 0) t.toJson()];

  /// Why it can't be saved against [due], or null.
  String? problem(double due, {bool advance = false}) {
    final paid = (total * 100).round(), owed = (due * 100).round();
    if (paid > owed) return 'Received is more than the ₹${due.toStringAsFixed(2)} due.';
    if (paid < owed && !tenders.any((t) => t.mode == 'credit')) {
      return 'Payments must add up to ₹${due.toStringAsFixed(2)}, or add ${advance ? 'Due on delivery' : 'Credit'} for the rest.';
    }
    return null;
  }

  @override
  void dispose() {
    for (final t in tenders) {
      t.dispose();
    }
    super.dispose();
  }
}

/// The methods paying [due]; Credit is one of the modes.
class PaymentPicker extends StatelessWidget {
  final PaymentDraft draft;
  final double due;
  final bool advance;
  const PaymentPicker({super.key, required this.draft, required this.due, this.advance = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TenderEditor(tenders: draft.tenders, due: due, advance: advance, onChanged: draft.changed),
        Text('${advance ? 'Advance' : 'Received'} ₹${draft.total.toStringAsFixed(2)} of ₹${due.toStringAsFixed(2)}',
            style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ]),
    );
  }
}

bool _office(WidgetRef ref) {
  final t = ref.read(tokenProvider);
  return t.roleId == 1 && !t.fieldMode;
}

/// Saves a payment as a receipt: the office series for the admin; for field
/// staff the phone's series, queued so it syncs when online. [clientOrderId]
/// names the order it was taken for (its localOrderId). Throws StateError
/// when the phone has no series yet.
Future<Receipt> recordPayment(
  WidgetRef ref, {
  required int shopId,
  String? shopName,
  required List<Map<String, dynamic>> tenders,
  String? notes,
  String? clientOrderId,
}) async {
  final invoices = ref.read(invoiceProvider.notifier);
  final total = tenders.fold<double>(0, (s, t) => s + (t['amount'] as num));
  if (_office(ref)) {
    final id = await invoices.createReceipt({
      'shop_id': shopId,
      'tenders': tenders,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
      'client_order_id': ?clientOrderId,
    });
    return invoices.receipt(id);
  }
  final no = await invoices.takeNextNumber('receipt');
  final date = nowIst().toIso8601String().substring(0, 10);
  final payload = {
    'client_receipt_id': const Uuid().v4(),
    'receipt_no': no,
    'receipt_date': date,
    'shop_id': shopId,
    'tenders': tenders,
    if (notes != null && notes.isNotEmpty) 'notes': notes,
    'client_order_id': ?clientOrderId,
  };
  await invoices.queueVanSale(QueuedInvoice(
    kind: 'receipt',
    localId: payload['client_receipt_id'] as String,
    invoiceNo: no,
    shopName: shopName,
    invoiceDate: date,
    total: total,
    payload: payload,
    status: 'pending',
  ));
  // Sends it now when online; offline it waits for the next sync.
  invoices.syncVanSales().then((_) {}, onError: (_) {});
  return Receipt(
    receiptId: 0,
    receiptNo: no,
    receiptDate: date,
    shopId: shopId,
    shopName: shopName,
    empName: ref.read(adminloginViewModelProvider).name,
    total: total,
    notes: notes == null || notes.isEmpty ? null : notes,
    tenders: [for (final t in tenders) ReceiptTender.fromJson(t)],
  );
}

/// A sheet taking payment of [due]: [title], [summary], the methods, then
/// [action]. It opens paid in full by the first mode of the list (this
/// phone's most used, else Cash); Credit is in the list for credit or a part
/// payment. The tenders to record (none when it all goes on credit); null
/// when dismissed.
Future<List<Map<String, dynamic>>?> showPaymentSheet(
  BuildContext context, {
  required String title,
  required String summary,
  required double due,
  required String action,
  bool advance = false,
  ValueNotifier<String>? deliveryDate,
}) async {
  // A double tap on the button that opens it opens it once.
  if (_sheetOpen) return null;
  _sheetOpen = true;
  try {
    return await _showPaymentSheet(context, title: title, summary: summary, due: due, action: action, advance: advance, deliveryDate: deliveryDate);
  } finally {
    _sheetOpen = false;
  }
}

bool _sheetOpen = false;

Future<List<Map<String, dynamic>>?> _showPaymentSheet(
  BuildContext context, {
  required String title,
  required String summary,
  required double due,
  required String action,
  bool advance = false,
  ValueNotifier<String>? deliveryDate,
}) async {
  final draft = PaymentDraft();
  await ModeUsage.load();
  if (due > 0) {
    draft.tenders.first
      ..mode = ModeUsage.sorted(tenderModes).first.key
      ..amount.text = due.toStringAsFixed(2);
  }
  if (!context.mounted) return null;
  String? problem;
  var closing = false;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(sheet).viewInsets.bottom + 16),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(summary),
            if (deliveryDate != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.event_outlined),
                title: Text('Deliver on ${deliveryDateLabel(deliveryDate.value)}'),
                trailing: const Text('Change'),
                onTap: () async {
                  final picked = await pickDeliveryDate(sheet, deliveryDate.value);
                  if (picked != null) set(() => deliveryDate.value = picked);
                },
              ),
            const SizedBox(height: 12),
            if (due > 0) PaymentPicker(draft: draft, due: due, advance: advance) else const Text('Fully paid.', style: TextStyle(color: Colors.green)),
            if (problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(problem!, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE8720C), padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () {
                final p = due > 0 ? draft.problem(due, advance: advance) : null;
                if (p != null) return set(() => problem = p);
                // A second tap while it closes would pop the screen below.
                if (closing) return;
                closing = true;
                Navigator.pop(sheet, true);
              },
              child: Text(action),
            ),
          ]),
        ),
      ),
    ),
  );
  // Not disposed: the sheet's fields are still animating out.
  if (ok != true) return null;
  if (due > 0) ModeUsage.record(draft.tenders);
  return draft.json;
}

/// One-tap delivery (SO, ASM or admin): shows what the order costs, what was
/// paid with it and what is still due, takes any payment, then marks it
/// delivered (offline-safe for field staff). True when delivered. A second
/// tap while one runs for the same order does nothing (no double payment).
Future<bool> deliverWithPayment(BuildContext context, WidgetRef ref, Order order) async {
  final key = order.localOrderId ?? order.serverOrderId;
  if (!_delivering.add(key)) return false;
  try {
    return await _deliverWithPayment(context, ref, order);
  } finally {
    _delivering.remove(key);
  }
}

final _delivering = <Object?>{};

Future<bool> _deliverWithPayment(BuildContext context, WidgetRef ref, Order order) async {
  void say(String text, {bool bad = false}) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text), backgroundColor: bad ? Colors.red : null));
  if (order.status == 'pending_approval') {
    say('This order is waiting for approval.', bad: true);
    return false;
  }
  final settings = ref.read(settingsProvider);
  if (settings.invoicingEnabled && order.invoiceId == null) {
    // Field staff invoice it here, from their phone's series.
    if (!_office(ref) && settings.vanSalesEnabled) return _invoiceAndDeliver(context, ref, order, say);
    say('Invoice this order before delivering it.', bad: true);
    return false;
  }
  final paid = order.paidAmount ?? 0;
  final due = (order.payable - paid).clamp(0, order.payable).toDouble();
  final tenders = await showPaymentSheet(
    context,
    title: 'Deliver to ${order.shopNamep ?? 'the shop'}',
    summary: '${order.invoiceTotal != null ? 'Invoice' : 'Order'} ₹${order.payable.toStringAsFixed(2)}'
        '${paid > 0 ? ' · paid ₹${paid.toStringAsFixed(2)}' : ''} · due ₹${due.toStringAsFixed(2)}',
    due: due,
    action: 'Mark delivered',
  );
  if (tenders == null || !context.mounted) return false;
  try {
    if (tenders.isNotEmpty) {
      await recordPayment(ref, shopId: order.shopId, shopName: order.shopNamep, tenders: tenders, clientOrderId: order.localOrderId);
    }
    final orders = ref.read(ordersViewModelProvider.notifier);
    final login = ref.read(adminloginViewModelProvider);
    if (_office(ref)) {
      await orders.markDeliveredNow([order.serverOrderId!], login.companyId ?? '');
    } else {
      await orders.markDeliveredByLocalIds([?order.localOrderId], [?order.serverOrderId]);
      await orders.getAllOrders(login.userId);
    }
    if (context.mounted) say(tenders.isEmpty ? 'Delivered' : 'Delivered and payment recorded');
    return true;
  } catch (e) {
    if (context.mounted) say(e is StateError ? e.message : errorMessage(e), bad: true);
    return false;
  }
}

/// A booked order not yet invoiced, delivered by field staff: invoiced now
/// with the next number of this phone's series (queued, offline-safe), then
/// any payment of what the advance left due. Once the order is on the server
/// the server invoices that same order from its booked lines and delivers it
/// (no second order: the advance and this payment both stay on it). One still
/// queued here is sold as a van sale of its lines instead, and never sent.
Future<bool> _invoiceAndDeliver(BuildContext context, WidgetRef ref, Order order, void Function(String, {bool bad}) say) async {
  final settings = ref.read(settingsProvider);
  final paid = order.paidAmount ?? 0;
  final totalPaise = toPaise(order.totalPrice);
  final total = toRupees(totalPaise + roundOff(totalPaise, settings.roundOffEnabled));
  final due = (total - paid).clamp(0, total).toDouble();
  final tenders = await showPaymentSheet(
    context,
    title: 'Invoice & deliver to ${order.shopNamep ?? 'the shop'}',
    summary: 'Invoice ₹${total.toStringAsFixed(2)}'
        '${paid > 0 ? ' · advance ₹${paid.toStringAsFixed(2)}' : ''} · due ₹${due.toStringAsFixed(2)}',
    due: due,
    action: 'Create invoice & deliver',
  );
  if (tenders == null || !context.mounted) return false;
  final invoices = ref.read(invoiceProvider.notifier);
  final orders = ref.read(ordersViewModelProvider.notifier);
  try {
    final invoiceNo = await invoices.takeNextNumber();
    final clientInvoiceId = const Uuid().v4();
    // After any sync running now: the order may just have reached the server.
    final closing = await orders.heldToClose([order]);
    final serverId = closing.serverIds.firstOrNull;
    if (tenders.isNotEmpty) {
      await recordPayment(ref, shopId: order.shopId, shopName: order.shopNamep, tenders: tenders,
          // A van sale's own order carries client_invoice_id as its client_order_id.
          clientOrderId: serverId != null ? order.localOrderId : clientInvoiceId);
    }
    final date = nowIst().toIso8601String().substring(0, 10);
    await invoices.queueVanSale(QueuedInvoice(
      localId: clientInvoiceId,
      invoiceNo: invoiceNo,
      shopName: order.shopNamep,
      invoiceDate: date,
      total: total,
      status: 'pending',
      payload: {
        'client_invoice_id': clientInvoiceId,
        'invoice_no': invoiceNo,
        'invoice_date': date,
        'client_total': total,
        if (serverId != null)
          'order_id': serverId
        else ...{
          'sold_at': DateTime.now().toUtc().toIso8601String(),
          'shop_id': order.shopId,
          'discount_pct': order.discountPct,
          'discount_amount': order.discountPct > 0 ? 0 : order.discountAmount,
          'price_list_id': order.priceListId ?? 0,
          'notes': ?order.notes,
          'items': [
            // A scheme's free lines are added again by the server.
            for (final i in order.items)
              if (!(i.isFree && i.schemeId != null))
                {
                  'product_id': i.productId,
                  'sub_item_id': i.subItemId == 0 ? null : i.subItemId,
                  'quantity': i.quantity,
                  'loose_qty': i.looseQty,
                  'price': i.price,
                  'discount_pct': i.discountPct,
                  'discount_amount': i.discountPct > 0 ? 0 : i.discountAmount,
                  if (settings.gstEnabled) 'tax_rate': i.taxRate,
                  if (settings.gstEnabled) 'hsn_code': i.hsnCode,
                },
          ],
        },
      },
    ));
    // Still queued here: never sent, this sale delivered it.
    for (final localId in closing.queued) {
      await orders.deleteQueued(localId);
    }
    // Delivered on this phone now (the server's copy says so once the sale
    // syncs); no delivery to send, the sale delivers it.
    if (serverId != null) await orders.markDeliveredByLocalIds([?order.localOrderId], const []);
    // Sent before the list refresh, which would otherwise undo the mark.
    await invoices.syncVanSales();
    await orders.getAllOrders(ref.read(adminloginViewModelProvider).userId);
    if (context.mounted) say('Invoice $invoiceNo · delivered${tenders.isEmpty ? '' : ' and payment recorded'}');
    return true;
  } catch (e) {
    if (context.mounted) say(e is StateError ? e.message : errorMessage(e), bad: true);
    return false;
  }
}
