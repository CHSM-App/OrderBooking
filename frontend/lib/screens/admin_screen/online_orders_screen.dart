import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:share_plus/share_plus.dart';

// The shop ordering link (FEATURE_PLAN Phase 8): the admin's queue of orders
// shops placed from their link, and each shop's link.

const _kOrange = Color(0xFFE8720C);

String _units(Map l) {
  final unit = l['available_unit'] == null ? '' : ' ${(l['available_unit'] as num).toString().replaceAll(RegExp(r'\.0$'), '')} ${l['measuring_unit'] ?? ''}';
  final q = l['quantity'] ?? 0, loose = l['loose_qty'] ?? 0;
  final qty = l['qty_per_box'] == null || loose == 0 ? '$q${l['qty_per_box'] == null ? '' : ' box'}'
      : q == 0 ? '$loose pcs' : '$q box + $loose pcs';
  return '${l['product_name'] ?? ''}$unit × $qty';
}

class OnlineOrdersScreen extends ConsumerStatefulWidget {
  const OnlineOrdersScreen({super.key});

  @override
  ConsumerState<OnlineOrdersScreen> createState() => _OnlineOrdersScreenState();
}

class _OnlineOrdersScreenState extends ConsumerState<OnlineOrdersScreen> {
  String _status = 'pending';
  late Future<List<dynamic>> _rows = _load();

  Future<List<dynamic>> _load() async => (await ref.read(apiServiceProvider).getPortalOrders({'status': _status})) as List;

  void _reload() => setState(() { _rows = _load(); });

  void _say(String text, {bool bad = false}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: bad ? Colors.red : null));

  Future<void> _accept(Map o) async {
    final staff = (o['staff'] as List? ?? const []).cast<Map>();
    int? employeeId;
    if (staff.length != 1) {
      // More than one (or no) SO in the region: the admin picks from everyone.
      final all = ref.read(employeeloginViewModelProvider).employeeList.value ?? const [];
      final choices = staff.isNotEmpty
          ? [for (final s in staff) (s['emp_id'] as int, '${s['emp_name']}')]
          : [for (final e in all) if (e.activeStatus == 0 && e.roleId == (o['type'] == 2 ? 3 : 2) && e.empId != null) (e.empId!, e.empName ?? '')];
      if (choices.isEmpty) {
        _say('Add a ${o['type'] == 2 ? 'ASM' : 'Sales Officer'} first: the order goes in their name.', bad: true);
        return;
      }
      employeeId = await showDialog<int>(
        context: context,
        builder: (d) => SimpleDialog(title: const Text('Whose order is it?'), children: [
          for (final c in choices) SimpleDialogOption(onPressed: () => Navigator.pop(d, c.$1), child: Text(c.$2)),
        ]),
      );
      if (employeeId == null) return;
    }
    try {
      final r = await ref.read(apiServiceProvider).acceptPortalOrder(o['portal_order_id'] as int, {'employee_id': ?employeeId}) as Map;
      final warnings = (r['warnings'] as List? ?? const []).join(' ');
      _say(['Order placed.', warnings].join(' ').trim());
      final companyId = ref.read(adminloginViewModelProvider).companyId ?? '';
      if (companyId.isNotEmpty) ref.read(ordersViewModelProvider.notifier).getOrderList(companyId, useCacheFirst: false);
      _reload();
    } catch (e) {
      _say(errorMessage(e), bad: true);
    }
  }

  Future<void> _reject(Map o) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reject the order?'),
        content: TextField(controller: reason, maxLength: 200, decoration: const InputDecoration(labelText: 'Reason (the shop sees it)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reject', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    final why = reason.text.trim();
    reason.dispose();
    if (ok != true) return;
    try {
      await ref.read(apiServiceProvider).rejectPortalOrder(o['portal_order_id'] as int, {if (why.isNotEmpty) 'reason': why});
      _say('Order rejected.');
      _reload();
    } catch (e) {
      _say(errorMessage(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(title: const Text('Online orders'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'pending', label: Text('Waiting')),
              ButtonSegment(value: 'accepted', label: Text('Accepted')),
              ButtonSegment(value: 'all', label: Text('All')),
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
                      child: Text('No online orders. Send a shop its ordering link from the shop\'s page.', textAlign: TextAlign.center),
                    ),
                  ]);
                }
                return ListView(padding: const EdgeInsets.all(12), children: [
                  for (final o in rows)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text('${o['shop_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                            Text('₹${(o['total'] as num).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                          Text([
                            '${o['created_at']}'.substring(0, 10),
                            if (o['region_name'] != null) '${o['region_name']}',
                            if (o['status'] != 'pending') '${o['status']}',
                          ].join(' · '), style: const TextStyle(color: Colors.black54, fontSize: 12)),
                          const SizedBox(height: 6),
                          for (final l in (o['items'] as List).cast<Map>()) Text(_units(l), style: const TextStyle(fontSize: 13)),
                          if (o['notes'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Note: ${o['notes']}', style: const TextStyle(fontStyle: FontStyle.italic))),
                          if (o['reject_reason'] != null) Text('Rejected: ${o['reject_reason']}', style: const TextStyle(color: Colors.red)),
                          if (o['status'] == 'pending')
                            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                              TextButton(onPressed: () => _reject(o), child: const Text('Reject', style: TextStyle(color: Colors.red))),
                              const SizedBox(width: 8),
                              FilledButton(style: FilledButton.styleFrom(backgroundColor: _kOrange), onPressed: () => _accept(o), child: const Text('Accept')),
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

/// The shop page's "Ordering link" card (admin, while Retailer ordering is on).
class PortalLinkCard extends ConsumerStatefulWidget {
  final int shopId;
  final String shopName;
  const PortalLinkCard({super.key, required this.shopId, required this.shopName});

  @override
  ConsumerState<PortalLinkCard> createState() => _PortalLinkCardState();
}

class _PortalLinkCardState extends ConsumerState<PortalLinkCard> {
  late Future<dynamic> _link = ref.read(apiServiceProvider).getPortalLink(widget.shopId);

  Future<void> _set(Future<dynamic> Function() call) async {
    try {
      final r = call();
      setState(() { _link = r; });
      await r;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
      setState(() { _link = ref.read(apiServiceProvider).getPortalLink(widget.shopId); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiServiceProvider);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: FutureBuilder<dynamic>(
          future: _link,
          builder: (_, snap) {
            final l = snap.data as Map?;
            final url = l?['url'] as String?;
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Ordering link', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              Text(
                snap.hasError
                    ? errorMessage(snap.error!)
                    : !snap.hasData
                        ? 'Loading…'
                        : url ?? 'The shop can order, and see its invoices and balance, from a link. It signs in with a code sent to the shop\'s mobile.',
                style: const TextStyle(color: Colors.black54, fontSize: 13),
              ),
              if (l != null && l['has_mobile'] == false)
                const Text('Add the shop\'s mobile number first: the sign-in code goes there.', style: TextStyle(color: Colors.red, fontSize: 13)),
              if (snap.hasData)
                Wrap(spacing: 8, children: [
                  if (url == null)
                    TextButton(onPressed: () => _set(() => api.newPortalLink(widget.shopId, {})), child: const Text('Create link'))
                  else ...[
                    TextButton.icon(
                      icon: const Icon(Icons.share, size: 18),
                      label: const Text('Share'),
                      onPressed: () => SharePlus.instance.share(ShareParams(text: 'Order from us online, ${widget.shopName}: $url')),
                    ),
                    TextButton(onPressed: () => _set(() => api.newPortalLink(widget.shopId, {})), child: const Text('New link')),
                    TextButton(
                      onPressed: () => _set(() => api.deletePortalLink(widget.shopId)),
                      child: const Text('Turn off', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ]),
            ]);
          },
        ),
      ),
    );
  }
}
