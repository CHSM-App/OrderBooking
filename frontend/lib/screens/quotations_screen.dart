import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

// Quotations (FEATURE_PLAN Phase 8): an order kept for a shop, shared as a
// page, placed later with one tap. Online only (the number comes from the server).

const _kOrange = Color(0xFFE8720C);

/// Saves [body] (an order as POST api/orders takes it) as a quotation after
/// asking how long it holds; then offers to share its link.
Future<bool> saveQuotation(BuildContext context, WidgetRef ref, Map<String, dynamic> body) async {
  final days = await showDialog<int>(
    context: context,
    builder: (d) => SimpleDialog(
      title: const Text('Save as quotation'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text('Prices hold for:', style: TextStyle(color: Colors.black54)),
        ),
        for (final n in const [7, 15, 30])
          SimpleDialogOption(onPressed: () => Navigator.pop(d, n), child: Text('$n days')),
        SimpleDialogOption(onPressed: () => Navigator.pop(d, 0), child: const Text('No end date')),
      ],
    ),
  );
  if (days == null || !context.mounted) return false;
  final until = days == 0 ? null : DateTime.now().add(Duration(days: days)).toIso8601String().substring(0, 10);
  try {
    final r = await ref.read(apiServiceProvider).createQuotation({...body, 'valid_until': ?until}) as Map;
    if (!context.mounted) return true;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Quotation ${r['quotation_no']}'),
        content: Text('Saved for ₹${(r['total'] as num).toStringAsFixed(2)}. Share it with the shop, and place the order from Quotations when they agree.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Done')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kOrange),
            onPressed: () => SharePlus.instance.share(ShareParams(text: 'Quotation ${r['quotation_no']}: ${r['url']}')),
            child: const Text('Share'),
          ),
        ],
      ),
    );
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    }
    return false;
  }
}

/// Quotations: the SO's own, or all for an admin.
class QuotationsScreen extends ConsumerStatefulWidget {
  const QuotationsScreen({super.key});

  @override
  ConsumerState<QuotationsScreen> createState() => _QuotationsScreenState();
}

class _QuotationsScreenState extends ConsumerState<QuotationsScreen> {
  String _status = 'open';
  late Future<List<dynamic>> _rows = _load();

  Future<List<dynamic>> _load() async =>
      (await ref.read(apiServiceProvider).getQuotations({'status': _status})) as List;

  void _reload() => setState(() { _rows = _load(); });

  Future<void> _run(Future<dynamic> Function() call, String done) async {
    try {
      final r = await call();
      if (!mounted) return;
      final warnings = r is Map ? (r['warnings'] as List?)?.map((w) => '$w').join(' ') : null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text([done, ?warnings].join(' '))));
      _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    }
  }

  Future<bool> _sure(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(title: Text(title), content: Text(text), actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Yes')),
        ]),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiServiceProvider);
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(title: const Text('Quotations'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'open', label: Text('Open')),
              ButtonSegment(value: 'converted', label: Text('Ordered')),
              ButtonSegment(value: 'cancelled', label: Text('Cancelled')),
            ],
            selected: {_status},
            onSelectionChanged: (s) {
              _status = s.first;
              _reload();
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async => _reload(),
            child: FutureBuilder<List<dynamic>>(
              future: _rows,
              builder: (_, snap) {
                if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(errorMessage(snap.error!)))]);
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final rows = snap.data!.cast<Map>();
                if (rows.isEmpty) {
                  return ListView(children: const [
                    Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('No quotations. Make one from an order: review the order, then tap the quotation icon at the top.',
                          textAlign: TextAlign.center),
                    ),
                  ]);
                }
                return ListView(padding: const EdgeInsets.all(12), children: [
                  for (final q in rows)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text('${q['quotation_no']} · ${q['shop_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
                            Text('₹${(q['total'] as num).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                          const SizedBox(height: 4),
                          Text([
                            '${q['quotation_date']}'.substring(0, 10),
                            if (q['valid_until'] != null) 'valid until ${'${q['valid_until']}'.substring(0, 10)}',
                            if (q['emp_name'] != null) '${q['emp_name']}',
                          ].join(' · '), style: const TextStyle(color: Colors.black54, fontSize: 12)),
                          const SizedBox(height: 4),
                          Text([for (final l in (q['lines'] as List? ?? const []).cast<Map>()) '${l['product_name']} × ${l['quantity']}'].join(', '),
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                          Wrap(spacing: 4, children: [
                            TextButton.icon(
                              onPressed: () => SharePlus.instance.share(ShareParams(text: 'Quotation ${q['quotation_no']}: ${q['url']}')),
                              icon: const Icon(Icons.share, size: 18),
                              label: const Text('Share'),
                            ),
                            TextButton.icon(
                              onPressed: () => launchUrl(Uri.parse('${q['url']}'), mode: LaunchMode.externalApplication),
                              icon: const Icon(Icons.open_in_new, size: 18),
                              label: const Text('View'),
                            ),
                            if (q['status'] == 'open') ...[
                              TextButton.icon(
                                onPressed: () async {
                                  if (await _sure('Place the order?', 'An order for ${q['shop_name']} at today\'s prices and rules.')) {
                                    await _run(() => api.convertQuotation(q['quotation_id'] as int, {}), 'Order placed.');
                                  }
                                },
                                icon: const Icon(Icons.shopping_cart_checkout, size: 18),
                                label: const Text('Place order'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  if (await _sure('Cancel the quotation?', 'It can no longer be ordered.')) {
                                    await _run(() => api.cancelQuotation(q['quotation_id'] as int, {}), 'Quotation cancelled.');
                                  }
                                },
                                child: const Text('Cancel', style: TextStyle(color: Colors.red)),
                              ),
                            ],
                          ]),
                        ]),
                      ),
                    ),
                ]);
              },
            ),
          ),
        ),
      ]),
    );
  }
}
