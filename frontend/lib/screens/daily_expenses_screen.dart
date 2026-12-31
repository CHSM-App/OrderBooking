import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/widgets/delivery_date.dart';
import 'package:uuid/uuid.dart';

// Daily expenses (migration 043): a name and an amount, saved as they are, no
// approval (claims are expenses_screen.dart). A field user (the owner in field
// mode too) sees their own; the owner in the office sees the company's, their
// own marked Owner. Online.

const _kOrange = Color(0xFFE8720C);

String _rupees(num v) => '₹${v.toStringAsFixed(2)}';

class DailyExpensesScreen extends ConsumerStatefulWidget {
  /// The owner in the office: every entry of the company, with who added it.
  final bool office;
  const DailyExpensesScreen({super.key, this.office = false});

  @override
  ConsumerState<DailyExpensesScreen> createState() => _DailyExpensesScreenState();
}

class _DailyExpensesScreenState extends ConsumerState<DailyExpensesScreen> {
  late Future<Map<String, dynamic>> _data = _fetch();

  /// The last 30 days.
  Future<Map<String, dynamic>> _fetch() => ref.read(reportsRepositoryProvider).dailyExpenses(
        office: widget.office,
        from: nowIst().subtract(const Duration(days: 30)).toIso8601String().substring(0, 10),
      );

  Future<void> _reload() {
    setState(() {
      _data = _fetch();
    });
    return _data.then((_) {}, onError: (_) {});
  }

  Future<void> _add(List<String> titles) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddExpenseSheet(office: widget.office, titles: titles),
    );
    if (saved == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _data,
      builder: (_, snap) {
        final titles = [for (final t in (snap.data?['titles'] as List?) ?? const []) '$t'];
        return Scaffold(
          appBar: AppBar(title: const Text('Daily expenses'), backgroundColor: _kOrange, foregroundColor: Colors.white),
          floatingActionButton: FloatingActionButton.extended(
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add),
            label: const Text('Add expense'),
            onPressed: () => _add(titles),
          ),
          body: RefreshIndicator(onRefresh: _reload, child: _body(snap)),
        );
      },
    );
  }

  /// Scrollable in every state, so pull-to-refresh works.
  Widget _message(String text) => ListView(children: [
        const SizedBox(height: 160),
        Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center)),
      ]);

  Widget _body(AsyncSnapshot<Map<String, dynamic>> snap) {
    if (snap.hasError) return _message(errorMessage(snap.error!));
    final data = snap.data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    final rows = (data['expenses'] as List).cast<Map>();
    if (rows.isEmpty) return _message('No expenses in the last 30 days.\nTap Add expense to note one.');
    final days = <String, List<Map>>{};
    for (final r in rows) {
      (days['${r['expense_date']}'] ??= []).add(r);
    }
    num sum(List<Map> l) => l.fold<num>(0, (s, r) => s + (r['amount'] as num));
    const bold = TextStyle(fontWeight: FontWeight.w700);
    return ListView(padding: const EdgeInsets.only(bottom: 88), children: [
      ListTile(title: const Text('Last 30 days', style: bold), trailing: Text(_rupees(sum(rows)), style: bold)),
      for (final d in days.entries) ...[
        Container(
          color: const Color(0xFFF5F5F5),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(children: [
            Expanded(child: Text(deliveryDateLabel(d.key), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
            Text(_rupees(sum(d.value)), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
        for (final r in d.value)
          ListTile(
            dense: true,
            title: Text('${r['title']}', style: const TextStyle(fontSize: 15)),
            subtitle: widget.office
                ? Row(children: [
                    Flexible(child: Text('${r['name'] ?? ''}', overflow: TextOverflow.ellipsis)),
                    // The owner's own, in the office or in field mode.
                    if (r['by_owner'] == true) ...[const SizedBox(width: 6), const _OwnerTag()],
                  ])
                : null,
            trailing: Text(_rupees(r['amount'] as num), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
      ],
    ]);
  }
}

class _OwnerTag extends StatelessWidget {
  const _OwnerTag();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(color: _kOrange.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
        child: const Text('Owner', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _kOrange)),
      );
}

/// Name (suggested from the ones used before as it is typed; the five most
/// used as tags, a tap fills it) and amount.
class _AddExpenseSheet extends ConsumerStatefulWidget {
  final bool office;
  /// Names used before, most used first.
  final List<String> titles;
  const _AddExpenseSheet({required this.office, required this.titles});

  @override
  ConsumerState<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<_AddExpenseSheet> {
  final _title = TextEditingController();
  final _titleFocus = FocusNode();
  final _amount = TextEditingController();
  final _amountFocus = FocusNode();
  bool _saving = false;
  String? _error;
  // Kept across retries so a flaky network can't add it twice.
  final _clientId = const Uuid().v4();

  @override
  void dispose() {
    _title.dispose();
    _titleFocus.dispose();
    _amount.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  bool get _valid => _title.text.trim().isNotEmpty && (double.tryParse(_amount.text) ?? 0) > 0;

  void _pick(String t) {
    _title.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    _amountFocus.requestFocus();
  }

  Future<void> _save() async {
    if (!_valid || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(reportsRepositoryProvider).addDailyExpense(
            office: widget.office,
            title: _title.text.trim(),
            amount: double.parse(_amount.text),
            clientId: _clientId,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = errorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Add expense', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        if (widget.titles.isNotEmpty) ...[
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final t in widget.titles.take(5)) ActionChip(label: Text(t), onPressed: () => _pick(t)),
          ]),
          const SizedBox(height: 12),
        ],
        Autocomplete<String>(
          textEditingController: _title,
          focusNode: _titleFocus,
          optionsBuilder: (v) {
            final q = v.text.trim().toLowerCase();
            if (q.isEmpty) return const Iterable<String>.empty();
            return widget.titles.where((t) => t.toLowerCase().contains(q) && t.toLowerCase() != q);
          },
          onSelected: (_) => _amountFocus.requestFocus(),
          fieldViewBuilder: (_, controller, focus, _) => TextField(
            controller: controller,
            focusNode: focus,
            autofocus: true,
            maxLength: 100,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            // Next goes to the amount; it never swaps in a suggestion.
            onSubmitted: (_) => _amountFocus.requestFocus(),
            decoration: const InputDecoration(labelText: 'Expense (e.g. Petrol)', border: OutlineInputBorder(), counterText: ''),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amount,
          focusNode: _amountFocus,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,8}\.?\d{0,2}'))],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(labelText: 'Amount ₹', border: OutlineInputBorder()),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: Listenable.merge([_title, _amount]),
          builder: (_, _) => ElevatedButton(
            onPressed: _valid && !_saving ? _save : null,
            style: ElevatedButton.styleFrom(
                backgroundColor: _kOrange, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ),
      ]),
    );
  }
}
