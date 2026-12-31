import 'dart:io';
import 'package:order_booking_app/screens/payment_sheet.dart';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// import 'package:order_booking_app/data/local/offline_order_dao.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/presentation/viewModels/orders_viewmodel.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/screens/employee_screen/order_details.dart';
import 'package:order_booking_app/screens/employee_screen/order_printPdf.dart';
import 'package:order_booking_app/widgets/app_search_bar.dart';
import 'package:order_booking_app/widgets/delivery_date.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

// ── Brand tokens ──────────────────────────────────────────────────────────────
const _kPrimary = Color(0xFFE8720C);
const _kPrimaryLight = Color(0xFFFFF3E8);
const _kSurface = Color(0xFFFFFFFF);
const _kBackground = Color(0xFFFFFFFF);
const _kTextPrimary = Color(0xFF1A1A1A);
const _kTextSecondary = Color(0xFF6B6B6B);
const _kDivider = Color(0xFFEEEEEE);
const _kDelivered = Color(0xFF2E7D32); // green for delivered badge
const _kAlert = Color(0xFFDC2626); // overdue, cancelled

// ── Tabs and sections ─────────────────────────────────────────────────────────
/// Which Orders tab an order is on: 'open' (To Deliver), 'credit' (delivered,
/// not paid in full), 'history' (Completed: delivered and paid in full), or
/// 'cancelled' (on none).
String orderTab(Order o) {
  if (o.isCancelled) return 'cancelled';
  if (o.isDelivered != 1) return 'open';
  return toPaise(o.paidAmount ?? 0) >= toPaise(o.payable) ? 'history' : 'credit';
}

/// Where an open order sits on To Deliver, by what happens next: 'unsent' (on
/// this phone only), 'approval', 'invoice' (the office invoices it first),
/// 'overdue', its delivery day ('YYYY-MM-DD') or 'undated'; any other order,
/// its [orderTab]. [today] is 'YYYY-MM-DD'.
String orderSection(Order o, {required String today, required bool invoicing, required bool vanSales}) {
  final tab = orderTab(o);
  if (tab != 'open') return tab;
  if (o.serverOrderId == null) return 'unsent';
  if (o.status == 'pending_approval') return 'approval';
  // Field staff invoice at delivery with van sales (payment_sheet.dart).
  if (invoicing && !vanSales && o.invoiceId == null) return 'invoice';
  final d = o.deliveryDate;
  if (d == null) return 'undated';
  return d.compareTo(today) < 0 ? 'overdue' : d;
}

const _firstSections = ['unsent', 'approval', 'invoice', 'overdue'];

/// Open sections in the order work is done: [_firstSections], the delivery
/// days, then orders without one.
int _bySection(String a, String b) {
  int rank(String k) => k == 'undated' ? 5 : _firstSections.contains(k) ? _firstSections.indexOf(k) : 4;
  final r = rank(a) - rank(b);
  return r != 0 ? r : a.compareTo(b);
}

String _sectionLabel(String k) => switch (k) {
      'unsent' => 'Not sent yet',
      'approval' => 'Waiting approval',
      'invoice' => 'Waiting for invoice',
      'overdue' => 'Overdue',
      'undated' => 'No delivery date',
      _ => deliveryDateLabel(k),
    };

// ── Date group label ──────────────────────────────────────────────────────────
String _groupLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = today.subtract(const Duration(days: 1));
  final day = DateTime(d.year, d.month, d.day);

  if (day == today) return 'Today';
  if (day == yesterday) return 'Yesterday';

  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  if (d.year == now.year) return '${d.day} ${months[d.month - 1]}';
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

// ── Grouped list item ─────────────────────────────────────────────────────────
sealed class _ListItem {}

class _HeaderItem extends _ListItem {
  final String label;
  final double totalAmount;
  /// The section's key (see [orderSection]), or its day in Credit and Completed.
  final String key;
  final Color? color;
  _HeaderItem(this.label, this.totalAmount, this.key, {this.color});
}

class _OrderItem extends _ListItem {
  final Order order;
  final int number;
  /// [orderSection] of the order.
  final String section;
  _OrderItem(this.order, this.number, this.section);
}

// ── Page ──────────────────────────────────────────────────────────────────────
class OrdersListPage extends ConsumerStatefulWidget {
  const OrdersListPage({Key? key}) : super(key: key);

  @override
  ConsumerState<OrdersListPage> createState() => OrdersListPageState();
}

class OrdersListPageState extends ConsumerState<OrdersListPage>
    with SingleTickerProviderStateMixin {
  /// Back clears the selection first; the bottom nav asks before changing tab.
  bool get isSelecting => _isSelectionMode;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  /// The [orderTab] shown. 'open' (default): by what happens next. 'credit'
  /// and 'history': by day.
  String _tab = 'open';

  // ── Selection state ─────────────────────────────────────────────────────────
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = {};
  final Map<String, Order> _orderMap = {};
  final Map<String, int> _orderNumberMap = {};

  AnimationController? _bottomBarController;
  Animation<Offset>? _bottomBarSlide;

  @override
  void initState() {
    super.initState();
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _bottomBarController = controller;
    _bottomBarSlide = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: controller,
      curve: Curves.easeOutCubic,
    ));

    Future.microtask(() {
      ref
          .read(ordersViewModelProvider.notifier)
          .getAllOrders(ref.read(adminloginViewModelProvider).userId);
    });
  }

  Future<void> _refresh() async {
    await ref
        .read(ordersViewModelProvider.notifier)
        .getAllOrders(ref.read(adminloginViewModelProvider).userId);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _bottomBarController?.dispose();
    super.dispose();
  }

  // ── Selection helpers ───────────────────────────────────────────────────────
  // A cancelled order, or one waiting for approval, can't be marked delivered
  // (the server refuses it).
  static bool _selectable(Order o) => !o.isCancelled && o.status != 'pending_approval';

  void _enterSelectionMode(Order order) {
    if (!_selectable(order)) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isSelectionMode = true;
      _selectedIds.add(order.localOrderId!);
    });
    _bottomBarController?.forward();
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedIds.clear();
    });
    _bottomBarController?.reverse();
  }

  void _toggleOrder(Order order) {
    if (!_selectable(order)) return;
    setState(() {
      if (_selectedIds.contains(order.localOrderId)) {
        _selectedIds.remove(order.localOrderId);
        if (_selectedIds.isEmpty) _exitSelectionMode();
      } else {
        _selectedIds.add(order.localOrderId!);
      }
    });
  }

  bool _isDayFullySelected(List<Order> dayOrders) {
    final can = dayOrders.where(_selectable);
    return can.isNotEmpty && can.every((o) => _selectedIds.contains(o.localOrderId));
  }

  bool _isDayPartiallySelected(List<Order> dayOrders) {
    final any = dayOrders.any((o) => _selectedIds.contains(o.localOrderId));
    return any && !_isDayFullySelected(dayOrders);
  }

  void _toggleDay(List<Order> allDayOrders) {
    final dayOrders = allDayOrders.where(_selectable).toList();
    if (dayOrders.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (_isDayFullySelected(dayOrders)) {
        for (final o in dayOrders) _selectedIds.remove(o.localOrderId);
        if (_selectedIds.isEmpty) {
          _isSelectionMode = false;
          _bottomBarController?.reverse();
        }
      } else {
        for (final o in dayOrders) _selectedIds.add(o.localOrderId!);
        if (!_isSelectionMode) {
          _isSelectionMode = true;
          _bottomBarController?.forward();
        }
      }
    });
  }

  Future<void> _onMarkAsDelivered() async {
    final selected = _selectedIds.map((localId) => _orderMap[localId]).whereType<Order>().toList();
    // With invoicing on, only invoiced orders can be delivered (the server checks too).
    final deliverable = ref.read(settingsProvider).invoicingEnabled
        ? selected.where((o) => o.invoiceId != null).toList()
        : selected;
    if (deliverable.length < selected.length && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${selected.length - deliverable.length} order(s) need an invoice before delivery'),
        backgroundColor: Colors.orange,
      ));
    }
    final result = deliverable
        .map((o) => {
              'serverId': o.serverOrderId,
              'localId': o.localOrderId,
            })
        .toList();

    final localIds = result
        .map((e) => e['localId'])
        .whereType<String>()
        .toList();
    final serverIds = result
        .map((e) => e['serverId'])
        .whereType<int>()
        .toList();
    if (localIds.isNotEmpty) {
      await ref.read(ordersViewModelProvider.notifier).markDeliveredByLocalIds(localIds, serverIds);
      await ref.read(ordersViewModelProvider.notifier).getAllOrders(ref.read(adminloginViewModelProvider).userId);
    }

    debugPrint('Mark as delivered: $result');
    _exitSelectionMode();
  }

  void _onPrintSelected() {
    final selectedOrders = _selectedIds
        .map((localId) => _orderMap[localId])
        .whereType<Order>()
        .toList();
    if (selectedOrders.isEmpty) return;

    final orderNumbers = selectedOrders
        .map((o) => _orderNumberMap[o.localOrderId] ?? 0)
        .toList();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MultiOrderPrintPreviewPage(
          orders: selectedOrders,
          orderNumbers: orderNumbers,
        ),
      ),
    );
  }

  Future<void> _exportSelectedToExcel() async {
    final selectedOrders = _selectedIds
        .map((localId) => _orderMap[localId])
        .whereType<Order>()
        .toList();
    if (selectedOrders.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one order to export.')),
      );
      return;
    }

    try {
      final excel = xl.Excel.createExcel();
      final sheetName =
          excel.sheets.keys.contains('Sheet1') ? 'Sheet1' : 'Orders';
      final sheet = excel[sheetName];
      excel.setDefaultSheet(sheetName);

      sheet.appendRow([
        "Shop Name", 'Owner Name', 'Mobile No', 'Address',
        'Employee Name', 'Order Date/Time', 'Product',
        'Quantity', 'Unit', 'Price',
      ]);

      for (final order in selectedOrders) {
        if (order.items.isEmpty) {
          sheet.appendRow([
            order.shopNamep ?? '', order.ownerName ?? '',
            order.mobileNo ?? '', order.address ?? '',
            order.empName ?? '', order.orderDate,
            '', '', '', '',
          ]);
        } else {
          for (int i = 0; i < order.items.length; i++) {
            final item = order.items[i];
            final isFirst = i == 0;
            sheet.appendRow([
              isFirst ? (order.shopNamep ?? '') : '',
              isFirst ? (order.ownerName ?? '') : '',
              isFirst ? (order.mobileNo ?? '') : '',
              isFirst ? (order.address ?? '') : '',
              isFirst ? (order.empName ?? '') : '',
              isFirst ? order.orderDate : '',
              item.productName ?? item.productId.toString(),
              item.quantity, item.productUnit, item.price,
            ]);
          }
        }
        sheet.appendRow(['', '', '', '', '', '', '', '', '', '']);
      }

      final bytes = excel.encode();
      if (bytes == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to generate Excel file.')),
        );
        return;
      }

      final tempDir = await getTemporaryDirectory();
      final fileName =
          'orders_${DateTime.now().toIso8601String().replaceAll(':', '-')}.xlsx';
      final filePath = p.join(tempDir.path, fileName);
      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);

      if (!mounted) return;

      await Share.shareXFiles(
        [XFile(filePath, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        subject: 'Orders Export',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  // ── Sort newest first ───────────────────────────────────────────────────────
  List<Order> _sortDesc(List<Order> orders) {
    // Each date parsed once, not twice per comparison.
    final keyed = [for (final o in orders) (order: o, date: DateTime.tryParse(o.orderDate))];
    keyed.sort((a, b) {
      final da = a.date, db = b.date;
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    });
    return [for (final k in keyed) k.order];
  }

  // ── Build grouped list items ────────────────────────────────────────────────
  /// The orders under each heading on screen, by [_HeaderItem.key].
  final Map<String, List<Order>> _sectionOrders = {};

  List<_ListItem> _buildItems(List<Order> rawOrders) {
    _orderMap.clear();
    _orderNumberMap.clear();
    _sectionOrders.clear();

    // Numbered over every order, so an order keeps its number on every tab.
    final sorted = _sortDesc(rawOrders);
    for (var i = 0; i < sorted.length; i++) {
      final id = sorted[i].localOrderId;
      if (id != null) _orderNumberMap[id] = sorted.length - i;
    }

    final settings = ref.watch(settingsProvider);
    final today = nowIst().toIso8601String().substring(0, 10);
    // Credit and Completed: newest first, by the day ordered. To Deliver: oldest first, by section.
    final byDay = _tab != 'open';
    final labels = <String, String>{};
    for (final o in byDay ? sorted : sorted.reversed) {
      if (orderTab(o) != _tab) continue;
      final id = o.localOrderId;
      if (id != null) _orderMap[id] = o;
      if (_searchQuery.isNotEmpty && !_matches(o, _orderNumberMap[id] ?? 0)) continue;
      String key;
      if (byDay) {
        final d = DateTime.tryParse(o.orderDate);
        if (d == null) continue;
        key = _dayOnly(d).toIso8601String();
        labels[key] ??= _groupLabel(d);
      } else {
        key = orderSection(o, today: today, invoicing: settings.invoicingEnabled, vanSales: settings.vanSalesEnabled);
      }
      (_sectionOrders[key] ??= []).add(o);
    }

    final keys = _sectionOrders.keys.toList();
    if (!byDay) keys.sort(_bySection);
    final items = <_ListItem>[];
    for (final k in keys) {
      final orders = _sectionOrders[k]!;
      // On Credit, what is still due.
      final total = orders.fold<double>(0.0, (s, o) => s + o.payable - (_tab == 'credit' ? o.paidAmount ?? 0 : 0));
      items.add(_HeaderItem('${labels[k] ?? _sectionLabel(k)} · ${orders.length}', total, k,
          color: k == 'overdue' ? _kAlert : null));
      for (final o in orders) {
        items.add(_OrderItem(o, _orderNumberMap[o.localOrderId] ?? 0, byDay ? _tab : k));
      }
    }
    return items;
  }

  bool _matches(Order order, int number) {
    final q = _searchQuery;
    if (number.toString().contains(q)) return true;
    if ((order.shopNamep ?? '').toLowerCase().contains(q)) return true;
    if ((order.empName ?? '').toLowerCase().contains(q)) return true;
    if (order.totalPrice.toString().contains(q)) return true;
    final d = DateTime.tryParse(order.orderDate);
    if (d != null) {
      const m = [
        'jan', 'feb', 'mar', 'apr', 'may', 'jun',
        'jul', 'aug', 'sep', 'oct', 'nov', 'dec'
      ];
      final s =
          '${m[d.month - 1]} ${d.day} ${d.year} ${d.day}/${d.month}/${d.year}';
      if (s.contains(q)) return true;
    }
    for (final item in order.items) {
      if ((item.productName ?? '').toLowerCase().contains(q)) return true;
    }
    return false;
  }

  // ── Build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ordersViewModelProvider);
    final slide = _bottomBarSlide;
    // The bottom nav keeps every tab built: hidden behind another tab, a
    // selection must not hold the back button.
    final selecting = _isSelectionMode && Visibility.of(context);

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) _exitSelectionMode();
      },
      child: Scaffold(
        backgroundColor: _kBackground,
        body: SafeArea(
          child: Column(
            children: [
              _buildSearchBar(),
              _buildViewBar(),
              if (ref.watch(invoiceProvider.select((s) => s.needsAttention)) > 0)
                MaterialBanner(
                  backgroundColor: const Color(0xFFFEE2E2),
                  leading: const Icon(Icons.error_outline, color: Colors.red),
                  content: Text('${ref.watch(invoiceProvider.select((s) => s.needsAttention))} invoice(s) or payment(s) from this phone were not accepted'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => const VanSalesAttentionScreen())),
                      child: const Text('View'),
                    ),
                  ],
                ),
              Expanded(child: _buildBody(state)),
            ],
          ),
        ),
        bottomNavigationBar: (slide != null && _isSelectionMode)
            ? SlideTransition(
                position: slide,
                child: _buildBottomBar(),
              )
            : null,
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      color: _kSurface,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          if (_isSelectionMode)
            GestureDetector(
              onTap: _exitSelectionMode,
              child: const Padding(
                padding: EdgeInsets.only(right: 10),
                child: Icon(Icons.close_rounded, color: _kPrimary, size: 22),
              ),
            ),
          Expanded(
            child: AppSearchBar(
              controller: _searchController,
              hintText: 'Search by shop, product, amount…',
              onChanged: (v) =>
                  setState(() => _searchQuery = v.toLowerCase().trim()),
            ),
          ),
        ],
      ),
    );
  }

  // ── To Deliver | Credit | Completed ─────────────────────────────────────────
  Widget _buildViewBar() {
    final orders = ref.watch(ordersViewModelProvider).orders?.valueOrNull ?? const <Order>[];
    int count(String tab) => orders.where((o) => orderTab(o) == tab).length;
    // Shrinks rather than wraps on a narrow phone.
    Widget label(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text));
    return Container(
      color: _kSurface,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'open', label: label('To Deliver (${count('open')})')),
            ButtonSegment(value: 'credit', label: label('Credit (${count('credit')})')),
            ButtonSegment(value: 'history', label: label('Completed')),
          ],
          selected: {_tab},
          showSelectedIcon: false,
          onSelectionChanged: (s) {
            _exitSelectionMode();
            setState(() => _tab = s.first);
          },
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: _kPrimaryLight,
            selectedForegroundColor: _kPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    final count = _selectedIds.length;
    return Container(
      decoration: BoxDecoration(
        color: _kSurface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
          16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
      child: Row(
        children: [
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _kPrimaryLight,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count selected',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _kPrimary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Only show "Mark as Delivered" on To Deliver
          if (_tab == 'open')
            Expanded(
              child: ElevatedButton.icon(
                onPressed: count > 0 ? _onMarkAsDelivered : null,
                icon: const Icon(Icons.local_shipping_rounded, size: 18),
                label: const Text(
                  'Mark as Delivered',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPrimary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _kDivider,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            )
          else
            const Spacer(),
          const SizedBox(width: 8),
          SizedBox(
            height: 46,
            child: OutlinedButton.icon(
              onPressed: count > 0
                  ? () {
                      showModalBottomSheet(
                        context: context,
                        useRootNavigator: true,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(16),
                          ),
                        ),
                        builder: (_) => SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                leading: const Icon(Icons.picture_as_pdf),
                                title: const Text('Export as PDF'),
                                onTap: () {
                                  Navigator.pop(context);
                                  _onPrintSelected();
                                },
                              ),
                              ListTile(
                                leading: const Icon(Icons.grid_on_rounded),
                                title: const Text('Export as Excel (.xlsx)'),
                                onTap: () async {
                                  Navigator.pop(context);
                                  await _exportSelectedToExcel();
                                },
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                      );
                    }
                  : null,
              icon: const Icon(Icons.file_download_rounded, size: 18),
              label: const Text(
                'Export',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _kPrimary,
                side: const BorderSide(color: _kPrimary, width: 1.5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ordersState state) {
    final hasOrders = state.orders?.value != null;
    if (state.isLoading && !hasOrders) return _wrapRefresh(_buildLoading());
    if (state.errorMessage != null && !hasOrders) {
      return _wrapRefresh(_buildError(state.errorMessage!));
    }
    if (state.orders == null) return _wrapRefresh(_buildEmpty());

    return state.orders!.when(
      data: (rawOrders) {
        final items = _buildItems(rawOrders);
        if (items.isEmpty) return _wrapRefresh(_buildEmpty());
        return _buildList(items);
      },
      loading: () => _wrapRefresh(_buildLoading()),
      error: (e, _) => _wrapRefresh(_buildError(e.toString())),
    );
  }

  Widget _buildList(List<_ListItem> items) {
    return RefreshIndicator(
      color: _kPrimary,
      backgroundColor: _kSurface,
      strokeWidth: 2.5,
      onRefresh: _refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          if (item is _HeaderItem) {
            final dayOrders = _sectionOrders[item.key] ?? [];
            return _DateHeader(
              item: item,
              isSelectionMode: _isSelectionMode,
              isFullySelected: _isDayFullySelected(dayOrders),
              isPartiallySelected: _isDayPartiallySelected(dayOrders),
              onToggle: () => _toggleDay(dayOrders),
            );
          }
          if (item is _OrderItem) {
            final isSelected =
                _selectedIds.contains(item.order.localOrderId);
            final s = item.section;
            return _OrderCard(
              order: item.order,
              orderNumber: item.number,
              isSelectionMode: _isSelectionMode,
              isSelected: isSelected,
              note: s == 'overdue' ? 'due ${deliveryDateLabel(item.order.deliveryDate!)}' : null,
              onLongPress: () => _enterSelectionMode(item.order),
              // Delivered, or waiting on the office: nothing to do here.
              onDeliver: s == 'credit' || s == 'history' || s == 'approval' || s == 'invoice'
                  ? null
                  : () async {
                      await deliverWithPayment(context, ref, item.order);
                      if (mounted) setState(() {});
                    },
              onTap: () {
                if (_isSelectionMode) {
                  _toggleOrder(item.order);
                } else {
                  Navigator.push<bool>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OrderDetailsPage(
                        order: item.order,
                        orderNumber: item.number,
                      ),
                    ),
                  ).then((changed) {
                    if (changed == true) _refresh(); // e.g. cancelled
                  });
                }
              },
            );
          }
          return const SizedBox.shrink();
        },
      ),
    );
  }

  Widget _wrapRefresh(Widget child) {
    return RefreshIndicator(
      color: _kPrimary,
      backgroundColor: _kSurface,
      strokeWidth: 2.5,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [SizedBox(height: 400, child: Center(child: child))],
      ),
    );
  }

  // ── States ──────────────────────────────────────────────────────────────────
  Widget _buildLoading() => const Center(
        child: CircularProgressIndicator(color: _kPrimary, strokeWidth: 2.5),
      );

  Widget _buildEmpty() => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                  color: _kPrimaryLight, shape: BoxShape.circle),
              child: const Icon(Icons.receipt_long_outlined,
                  size: 34, color: _kPrimary),
            ),
            const SizedBox(height: 16),
            Text(
              _searchQuery.isNotEmpty
                  ? 'No results found'
                  : switch (_tab) {
                      'credit' => 'No credit pending',
                      'history' => 'No completed orders yet',
                      _ => 'Nothing to deliver',
                    },
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: _kTextPrimary),
            ),
            const SizedBox(height: 6),
            Text(
              _searchQuery.isNotEmpty
                  ? 'Try a different search term.'
                  : switch (_tab) {
                      'credit' => 'Delivered orders not paid in full appear here.',
                      'history' => 'Orders delivered and paid in full appear here.',
                      _ => 'New orders appear here.',
                    },
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: _kTextSecondary),
            ),
          ],
        ),
      );

  Widget _buildError(String msg) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.08),
                    shape: BoxShape.circle),
                child: const Icon(Icons.error_outline_rounded,
                    size: 32, color: Colors.red),
              ),
              const SizedBox(height: 16),
              const Text('Something went wrong',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _kTextPrimary)),
              const SizedBox(height: 8),
              Text(msg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13, color: _kTextSecondary, height: 1.4)),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try Again',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPrimary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 28, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
      );
}

// ── Date section header ───────────────────────────────────────────────────────
class _DateHeader extends StatelessWidget {
  final _HeaderItem item;
  final bool isSelectionMode;
  final bool isFullySelected;
  final bool isPartiallySelected;
  final VoidCallback onToggle;

  const _DateHeader({
    required this.item,
    required this.isSelectionMode,
    required this.isFullySelected,
    required this.isPartiallySelected,
    required this.onToggle,
  });

  String _fmt(double v) {
    final parts = v.toStringAsFixed(2).split('.');
    var intPart = parts[0];
    final dec = parts[1];
    if (intPart.length > 3) {
      final last3 = intPart.substring(intPart.length - 3);
      var rem = intPart.substring(0, intPart.length - 3);
      rem = rem.replaceAll(RegExp(r'\B(?=(\d{2})+(?!\d))'), ',');
      intPart = '$rem,$last3';
    }
    return '₹$intPart.$dec';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: isSelectionMode
                ? GestureDetector(
                    onTap: onToggle,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _DayCheckbox(
                        isFullySelected: isFullySelected,
                        isPartiallySelected: isPartiallySelected,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Text(
            item.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: item.color ?? _kTextSecondary,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Container(height: 1, color: _kDivider)),
          const SizedBox(width: 8),
          Text(
            _fmt(item.totalAmount),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _kTextSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Day checkbox widget ───────────────────────────────────────────────────────
class _DayCheckbox extends StatelessWidget {
  final bool isFullySelected;
  final bool isPartiallySelected;

  const _DayCheckbox({
    required this.isFullySelected,
    required this.isPartiallySelected,
  });

  @override
  Widget build(BuildContext context) {
    final isAnySelected = isFullySelected || isPartiallySelected;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: isFullySelected ? _kPrimary : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isAnySelected ? _kPrimary : _kTextSecondary,
          width: 2,
        ),
      ),
      child: isFullySelected
          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
          : isPartiallySelected
              ? Center(
                  child: Container(
                    width: 10,
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: _kPrimary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                )
              : null,
    );
  }
}

// ── Order card ────────────────────────────────────────────────────────────────
class _OrderCard extends StatelessWidget {
  final Order order;
  final int orderNumber;
  final bool isSelectionMode;
  final bool isSelected;
  /// After the time and items, in red: "due Sat, 28 Dec" or "Cancelled".
  /// The heading it sits under says the rest.
  final String? note;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  /// One-tap delivery with payment; null when it can't be delivered.
  final VoidCallback? onDeliver;

  const _OrderCard({
    required this.order,
    required this.orderNumber,
    required this.isSelectionMode,
    required this.isSelected,
    this.note,
    required this.onTap,
    required this.onLongPress,
    this.onDeliver,
  });

  String _time(String raw) {
    try {
      final d = DateTime.parse(raw);
      final h = d.hour > 12 ? d.hour - 12 : (d.hour == 0 ? 12 : d.hour);
      final m = d.minute.toString().padLeft(2, '0');
      final p = d.hour >= 12 ? 'PM' : 'AM';
      return '$h:$m $p';
    } catch (_) {
      return '';
    }
  }

  /// A small coloured tag: Paid, Due.
  Widget _pill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
      );

  @override
  Widget build(BuildContext context) {
    const meta = TextStyle(fontSize: 11, color: _kTextSecondary);
    final paid = order.paidAmount ?? 0;
    final n = order.items.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Opacity(
        opacity: order.isCancelled ? 0.55 : 1,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? _kPrimary : _kDivider,
            width: isSelected ? 2 : 1,
          ),
          color: isSelected ? _kPrimaryLight : _kSurface,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            onLongPress: isSelectionMode ? null : onLongPress,
            borderRadius: BorderRadius.circular(11),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: isSelectionMode
                        ? Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: _OrderCheckbox(isSelected: isSelected),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // ── Shop and amount ─────────────────────────────────
                        Row(children: [
                          Expanded(
                            child: Text(
                              order.shopNamep ?? 'Unknown',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _kTextPrimary, letterSpacing: -0.2),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '₹${order.payable.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: isSelected ? _kPrimary : _kTextPrimary,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        // ── Time, items, status · Deliver ───────────────────
                        Row(children: [
                          Text('${_time(order.orderDate)} · $n item${n == 1 ? '' : 's'}', style: meta),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Wrap(spacing: 4, runSpacing: 2, children: [
                              // Paid with the order or at delivery; the rest is credit.
                              if (paid > 0 || order.isDelivered == 1)
                                toPaise(paid) >= toPaise(order.payable)
                                    ? _pill('Paid', _kDelivered)
                                    : _pill('Due ₹${(order.payable - paid).toStringAsFixed(2)}', const Color(0xFFD97706)),
                              if (note != null)
                                Text(note!, style: meta.copyWith(color: _kAlert, fontWeight: FontWeight.w600)),
                            ]),
                          ),
                          if (onDeliver != null && !isSelectionMode)
                            OutlinedButton.icon(
                              onPressed: onDeliver,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _kPrimary,
                                side: const BorderSide(color: _kPrimary),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              icon: const Icon(Icons.local_shipping_outlined, size: 14),
                              label: const Text('Deliver', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

// ── Order checkbox ────────────────────────────────────────────────────────────
class _OrderCheckbox extends StatelessWidget {
  final bool isSelected;
  const _OrderCheckbox({required this.isSelected});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: isSelected ? _kPrimary : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? _kPrimary : _kTextSecondary,
          width: 2,
        ),
      ),
      child: isSelected
          ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
          : null,
    );
  }
}
