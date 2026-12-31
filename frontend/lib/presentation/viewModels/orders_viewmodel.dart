import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/usecase/order_usecase.dart';

class ordersState {
  final bool isLoading;
  final String? errorMessage;
  final bool isSuccess;
  final AsyncValue<List<Order>>? orders;
  final String? companyId;
  final int? empId;
  // Admin list paging: more pages on the server, one loading now.
  final bool hasMore;
  final bool loadingMore;

  // ── SO (type == 1) today stats ──
  final int?    soTakenCount;
  final double? soTakenTotal;
  final int?    soDeliveredCount;
  final double? soDeliveredRevenue;

  // ── ASM (type == 2) today stats ──
  final int?    asmTakenCount;
  final double? asmTakenTotal;
  final int?    asmDeliveredCount;
  final double? asmDeliveredRevenue;

  // ── legacy fields (kept for backward compat) ──
  final double? todayRevenue;
  final int?    todayOrdars;
  final double? monthlyRevenue;
  final int?    deliveredCount;
  final double? deliveredRevenue;
  final double? takenTotalPrice;

  const ordersState({
    this.soTakenCount,
    this.soTakenTotal,
    this.soDeliveredCount,
    this.soDeliveredRevenue,
    this.asmTakenCount,
    this.asmTakenTotal,
    this.asmDeliveredCount,
    this.asmDeliveredRevenue,
    this.todayOrdars,
    this.todayRevenue,
    this.monthlyRevenue,
    this.deliveredCount,
    this.deliveredRevenue,
    this.takenTotalPrice,
    this.isLoading = false,
    this.isSuccess = false,
    this.errorMessage,
    this.orders,
    this.companyId,
    this.empId,
    this.hasMore = false,
    this.loadingMore = false,
  });

  ordersState copyWith({
    int?    soTakenCount,
    double? soTakenTotal,
    int?    soDeliveredCount,
    double? soDeliveredRevenue,
    int?    asmTakenCount,
    double? asmTakenTotal,
    int?    asmDeliveredCount,
    double? asmDeliveredRevenue,
    double? todayRevenue,
    double? monthlyRevenue,
    int?    todayOrdars,
    int?    deliveredCount,
    double? deliveredRevenue,
    double? takenTotalPrice,
    bool?   isLoading,
    String? errorMessage,
    bool?   isSuccess,
    final AsyncValue<List<Order>>? orders,
    bool?   hasMore,
    bool?   loadingMore,
  }) {
    return ordersState(
      soTakenCount:     soTakenCount     ?? this.soTakenCount,
      soTakenTotal:     soTakenTotal     ?? this.soTakenTotal,
      soDeliveredCount: soDeliveredCount ?? this.soDeliveredCount,
      soDeliveredRevenue: soDeliveredRevenue ?? this.soDeliveredRevenue,
      asmTakenCount:    asmTakenCount    ?? this.asmTakenCount,
      asmTakenTotal:    asmTakenTotal    ?? this.asmTakenTotal,
      asmDeliveredCount: asmDeliveredCount ?? this.asmDeliveredCount,
      asmDeliveredRevenue: asmDeliveredRevenue ?? this.asmDeliveredRevenue,
      todayOrdars:      todayOrdars      ?? this.todayOrdars,
      todayRevenue:     todayRevenue     ?? this.todayRevenue,
      monthlyRevenue:   monthlyRevenue   ?? this.monthlyRevenue,
      deliveredCount:   deliveredCount   ?? this.deliveredCount,
      deliveredRevenue: deliveredRevenue ?? this.deliveredRevenue,
      takenTotalPrice:  takenTotalPrice  ?? this.takenTotalPrice,
      orders:           orders           ?? this.orders,
      isLoading:        isLoading        ?? this.isLoading,
      errorMessage:     errorMessage,
      isSuccess:        isSuccess        ?? this.isSuccess,
      hasMore:          hasMore          ?? this.hasMore,
      loadingMore:      loadingMore      ?? this.loadingMore,
    );
  }
}


class ordersStateNotifier extends StateNotifier<ordersState> {
  final OrderUsecase usecase;
  /// GET /api/reports/dashboard: the admin home's today numbers.
  final Future<Map<String, dynamic>> Function()? dashboard;

  ordersStateNotifier(this.usecase, {this.dashboard}) : super(ordersState());

  // ── Admin list: paged (GET /api/orders?limit=) ──────────────────────────────
  static const pageSize = 50;
  static const Map<String, dynamic> _firstScreen = {'stage': 'open', 'delivered': 0}; // To Deliver, no filters: the page cached on the phone
  Map<String, dynamic> _query = _firstScreen;
  // A newer load wins: an answer for older filters is dropped.
  int _request = 0;
  bool _admin = false;

  Future<void> addOrderLineItem(Order order) async {
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
      isSuccess: false,
    );
    try {
      await usecase.addProduct(order);
      state = state.copyWith(isLoading: false, isSuccess: true);
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
        isSuccess: false,
      );
    }
  }

  Future<void> getAllOrders(int empId) async {
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
      isSuccess: false,
    );

    try {
      final result = await usecase.getAllOrders(empId);
      state = state.copyWith(
        isLoading: false,
        isSuccess: true,
        orders: AsyncValue.data(result),
      );

      await countEmployeeOrders();
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
        isSuccess: false,
      );
    }
  }

  /// The admin list's first page. [query] (GET /api/orders filters) replaces
  /// the current filters; without it they stay (a refresh). The list on
  /// screen stays there during a refresh; new filters show the loader.
  Future<void> getOrderList(
    String companyId, {
    bool useCacheFirst = true,
    Map<String, dynamic>? query,
  }) async {
    _admin = true;
    if (query != null) _query = query;
    final request = ++_request;
    final firstScreen = _isFirstScreen(_query);
    countTodayOrders(); // in parallel; catches its own errors
    var hasCached = false;

    if (useCacheFirst && firstScreen) {
      try {
        final cached = await usecase.getCachedOrderList(companyId);
        if (cached.isNotEmpty && request == _request) {
          final hasDetailFields = cached.any((o) {
            final empOk  = (o.empName   ?? '').trim().isNotEmpty;
            final shopOk = (o.shopNamep ?? '').trim().isNotEmpty;
            final addrOk = (o.address   ?? '').trim().isNotEmpty;
            return empOk || shopOk || addrOk;
          });
          if (hasDetailFields) {
            hasCached = true;
            state = state.copyWith(
              isLoading: false,
              errorMessage: null,
              isSuccess: true,
              orders: AsyncValue.data(cached),
            );
          }
        }
      } catch (_) {}
    }

    if (request != _request) return;
    state = state.copyWith(
      isLoading: !hasCached && (query != null || state.orders?.valueOrNull == null),
      errorMessage: null,
      isSuccess: false,
      hasMore: false,
      loadingMore: false,
    );

    try {
      final page = await usecase.getOrderList(companyId, {..._query, 'limit': pageSize});
      if (request != _request) return;
      state = state.copyWith(
        isLoading: false,
        isSuccess: true,
        orders: AsyncValue.data(page),
        hasMore: page.length == pageSize,
      );
      if (firstScreen) usecase.cacheOrderList(companyId, page).ignore(); // best effort
    } catch (e) {
      if (request != _request) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: hasCached ? null : e.toString(),
        isSuccess: false,
      );
    }
  }

  static bool _isFirstScreen(Map<String, dynamic> q) => q.length == 2 && q['stage'] == 'open' && q['delivered'] == 0;

  /// The admin list's next page, when there is one and nothing is loading.
  Future<void> loadMoreOrders(String companyId) async {
    final have = state.orders?.valueOrNull;
    if (!_admin || have == null || !state.hasMore || state.loadingMore || state.isLoading) return;
    final request = _request;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await usecase.getOrderList(companyId, {..._query, 'limit': pageSize, 'offset': have.length});
      if (request != _request) return;
      // Orders placed meanwhile shift the pages: skip one already shown.
      final seen = {for (final o in have) o.serverOrderId};
      state = state.copyWith(
        orders: AsyncValue.data([...have, ...page.where((o) => seen.add(o.serverOrderId))]),
        hasMore: page.length == pageSize,
        loadingMore: false,
      );
    } catch (_) {
      if (request == _request) state = state.copyWith(loadingMore: false); // scrolling again retries
    }
  }

  /// Every order waiting for approval (its own list: the admin list is paged).
  Future<List<Order>> pendingApprovals(String companyId) =>
      usecase.getOrderList(companyId, {'status': 'pending_approval'});

  Future<void> getEmployeeOrders(int empId) async {
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
      isSuccess: false,
    );

    try {
      final result = await usecase.getEmployeeOrders(empId);

      state = state.copyWith(
        isLoading: false,
        isSuccess: true,
        orders: result.isEmpty
            ? AsyncValue.data([])
            : AsyncValue.data(result),
      );

      await countEmployeeOrders();
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
        isSuccess: false,
      );
    }
  }

  // ── Admin: today's counts split by type (SO = 1, ASM = 2) ──────────────────
  // From the server: the list on the phone is only its first page. Offline,
  // the last numbers stay. Cancelled orders are neither taken nor delivered.
  Future<void> countTodayOrders() async {
    if (!_admin || dashboard == null) return;
    try {
      final d = await dashboard!();
      int n(String k) => (d[k] as num?)?.toInt() ?? 0;
      double v(String k) => (d[k] as num?)?.toDouble() ?? 0.0;
      state = state.copyWith(
        soTakenCount:        n('so_taken'),
        soTakenTotal:        v('so_taken_value'),
        soDeliveredCount:    n('so_delivered'),
        soDeliveredRevenue:  v('so_delivered_value'),
        asmTakenCount:       n('asm_taken'),
        asmTakenTotal:       v('asm_taken_value'),
        asmDeliveredCount:   n('asm_delivered'),
        asmDeliveredRevenue: v('asm_delivered_value'),
        monthlyRevenue:      v('month_delivered_value'),
      );
    } catch (_) {}
  }

  // ── Employee: no type filter, just today's orders + delivered check ─────────
  Future<void> countEmployeeOrders() async {
    final list =
        state.orders?.maybeWhen(data: (v) => v, orElse: () => []) ?? [];

    final todayList     = list.where((o) => _isToday(o.orderDate)).toList();
    final deliveredList = todayList.where((o) => o.isDelivered == 1).toList();

    final takenCount   = todayList.length;
    final takenTotal   = todayList.fold<double>(0.0, (s, o) => s + o.totalPrice.toDouble());
    final delivCount   = deliveredList.length;
    final delivRevenue = deliveredList.fold<double>(0.0, (s, o) => s + o.totalPrice.toDouble());

    final monthlyRevenue = list
        .where((o) => _isThisMonth(o.orderDate) && o.isDelivered == 1)
        .fold<double>(0.0, (s, o) => s + o.totalPrice.toDouble());

    state = state.copyWith(
      todayOrdars:      takenCount,
      takenTotalPrice:  takenTotal,
      todayRevenue:     takenTotal,
      deliveredCount:   delivCount,
      deliveredRevenue: delivRevenue,
      monthlyRevenue:   monthlyRevenue,
    );
  }

  bool _isToday(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return false;
    try {
      final local = DateTime.parse(dateStr).toLocal();
      final now = DateTime.now();
      return local.year == now.year &&
          local.month == now.month &&
          local.day == now.day;
    } catch (_) {
      return false;
    }
  }

  bool _isThisMonth(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return false;
    try {
      final local = DateTime.parse(dateStr).toLocal();
      final now = DateTime.now();
      return local.year == now.year && local.month == now.month;
    } catch (_) {
      return false;
    }
  }

  /// Cancel an order (online). Throws so the screen can show why (e.g. already
  /// delivered). The caller refreshes its own list.
  Future<void> cancelOrder(int orderId, String reason) => usecase.cancelOrder(orderId, reason);

  /// Throws so the screen can say why (offline, or the order is no longer open).
  Future<void> setDeliveryDate(Order order, String? date) => usecase.setDeliveryDate(order, date);

  /// Open orders to deliver from [today] (the reminders): day -> shop names.
  Future<Map<String, List<String>>> deliveryDays(String today, {bool company = false}) =>
      usecase.deliveryDays(today, company: company);

  /// The shop's orders still to deliver (items held for the next visit), from
  /// the device: no network, so the order form can show them offline.
  Future<List<Order>> openOrdersForShop(int shopId) => usecase.openOrdersForShop(shopId);

  /// Held orders a van sale delivers, sorted for closing: [serverIds] go in
  /// the sale's close_order_ids (the server closes them); [queued] are still
  /// waiting to sync here and are dropped with [deleteQueued] once the sale
  /// is saved. Waits for an upload already running, so one half-sent counts
  /// as on the server.
  Future<({List<int> serverIds, List<String> queued})> heldToClose(List<Order> held) async {
    if (held.isEmpty) return (serverIds: <int>[], queued: <String>[]);
    await usecase.syncDone();
    final now = {for (final o in await usecase.openOrdersForShop(held.first.shopId)) o.localOrderId: o};
    final serverIds = <int>[], queued = <String>[];
    for (final h in held) {
      final o = now[h.localOrderId] ?? h;
      if (o.serverOrderId != null) {
        serverIds.add(o.serverOrderId!);
      } else {
        queued.add(o.localOrderId!);
      }
    }
    return (serverIds: serverIds, queued: queued);
  }

  Future<void> deleteQueued(String localOrderId) => usecase.deleteQueued(localOrderId);

  /// Admin "Mark delivered": straight to the server, then a fresh list.
  /// Throws so the screen can show what went wrong.
  Future<void> markDeliveredNow(List<int> orderIds, String companyId) async {
    await usecase.markDeliveredNow(orderIds);
    await getOrderList(companyId, useCacheFirst: false);
  }

  Future<void> markDeliveredByLocalIds(
    List<String> localIds,
    List<int> serverIds, {
    DateTime? deliveredOn,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null, isSuccess: false);
    try {
      await usecase.markDeliveredByLocalIds(
        localIds,
        serverIds,
        deliveredOn: deliveredOn,
      );
      state = state.copyWith(isLoading: false, isSuccess: true);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString(), isSuccess: false);
    }
  }
}