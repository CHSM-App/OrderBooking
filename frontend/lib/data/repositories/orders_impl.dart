import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/offline_order_dao.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/repository/orders_repo.dart';

class OrdersRepositoryImpl implements OrdersRepository {
  final ApiService _apiService;
  final OfflineOrderDao offlineOrderDao;

  OrdersRepositoryImpl(this._apiService, this.offlineOrderDao);

  @override
  Future<void> addProduct(Order order) async {
    try {
      await offlineOrderDao.insertOrder(order);
    } catch (e) {
      throw Exception('Failed to add order line item: $e');
    }
  }

  // One sync at a time: two overlapping runs would post the same queued
  // order twice (the server dedupes on localOrderId, but why ask).
  static Future<void>? _syncing;

  @override
  Future<void> syncOfflineOrders() {
    return _syncing ??= _syncOfflineOrders().whenComplete(() => _syncing = null);
  }

  @override
  Future<void> syncDone() => _syncing ?? Future.value();

  @override
  Future<List<Order>> openOrdersForShop(int shopId) => offlineOrderDao.openOrdersForShop(shopId);

  @override
  Future<void> deleteQueued(String localOrderId) => offlineOrderDao.deleteQueued(localOrderId);

  Future<void> _syncOfflineOrders() async {
    final orders = await offlineOrderDao.mapOrders(await offlineOrderDao.fetchPendingOrders());

    for (final order in orders) {
      final localOrderId = order.localOrderId!;
      try {
        final response = await _apiService.addOrder(_forApi(order));
        await offlineOrderDao.markSynced(localOrderId, response['order_id'] as int);
      } catch (e) {
        // Only a rejection by the server counts as a failed attempt (it stays
        // queued, shown with why in the sync list); offline or a server error
        // just waits for the next sync.
        if (isPermanentFailure(e)) {
          await offlineOrderDao.incrementRetry(localOrderId);
          await offlineOrderDao.setSyncError(localOrderId, errorMessage(e));
        }
      }
    }
  }

  // Orders queued before the units fix stored 0 for "no unit"; the API wants
  // null. Every field sent (see Order.toJson) is kept.
  static Order _forApi(Order o) {
    if (!o.items.any((i) => i.subItemId == 0)) return o;
    return Order(
      localOrderId: o.localOrderId,
      employeeId: o.employeeId,
      shopId: o.shopId,
      orderDate: o.orderDate,
      companyId: o.companyId,
      totalPrice: o.totalPrice,
      notes: o.notes,
      discountPct: o.discountPct,
      discountAmount: o.discountAmount,
      priceListId: o.priceListId,
      deliveryDate: o.deliveryDate,
      source: o.source,
      items: [
        for (final i in o.items)
          OrderItem(
            productId: i.productId,
            productName: i.productName,
            subItemId: i.subItemId == 0 ? null : i.subItemId,
            productUnit: i.productUnit,
            price: i.price,
            quantity: i.quantity,
            looseQty: i.looseQty,
            discountPct: i.discountPct,
            discountAmount: i.discountAmount,
            measuringUnit: i.measuringUnit,
            totalPrice: i.totalPrice,
          ),
      ],
    );
  }

  @override
  Future<List<Order>> getAllOrders(int empId) async {
    try {
      await syncOfflineOrders();
    } catch (_) {
      // Ignore sync errors and fall back to local data.
    }
    try {
      await syncServerOrdersToLocal(empId);
    } catch (_) {
      // Ignore sync errors and fall back to local data.
    }
    return offlineOrderDao.fetchAllOrders();
  }

  @override
  Future<void> syncServerOrdersToLocal(int employeeId) async {
    // Push pending delivered order ids before pulling latest orders
    try {
      await _syncDeliveredOrders();
    } catch (_) {
      // Ignore delivery sync errors; keep them pending.
    }

    // Ones this device has take the server's status and totals (delivered,
    // cancelled, or priced from the list); new ones are copied. One batch.
    await offlineOrderDao.mergeServerOrders(await _apiService.getOrders());
  }

  @override
  Future<void> markDeliveredByLocalIds(
    List<String> localIds,
    List<int> serverIds, {
    DateTime? deliveredOn,
  }) async {
    await offlineOrderDao.markDeliveredByLocalIds(localIds);
    await offlineOrderDao.insertDeliveredOrders(
      serverIds,
      deliveredOn: deliveredOn,
    );
  }

  @override
  Future<void> markDeliveredNow(List<int> orderIds) async {
    // Same delivered_on as the employee path (offline_order_dao.insertDeliveredOrders): today, date only.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day).toIso8601String();
    await _apiService.markDelivered([
      for (final id in orderIds) {'order_id': id, 'delivered_on': today},
    ]);
  }

  /// Online only: the server checks it is not delivered or invoiced yet.
  @override
  Future<void> setDeliveryDate(Order order, String? date) async {
    if (order.serverOrderId != null) {
      await _apiService.setDeliveryDate(order.serverOrderId!, {'delivery_date': date});
    }
    if (order.localOrderId != null) await offlineOrderDao.setDeliveryDate(order.localOrderId!, date);
  }

  @override
  Future<Map<String, List<String>>> deliveryDays(String today, {bool company = false}) async {
    if (!company) return offlineOrderDao.deliveryDays(today);
    return {
      for (final d in (await _apiService.getDeliveryDays()) as List)
        d['delivery_date'] as String: ((d['shops'] as String?) ?? '').split(', ').where((s) => s.isNotEmpty).toList(),
    };
  }

  @override
  Future<void> cancelOrder(int orderId, String reason) async {
    await _apiService.cancelOrder(orderId, {'reason': reason});
  }

  Future<void> _syncDeliveredOrders() async {
    final pendingRows = await offlineOrderDao.fetchPendingDeliveredOrders();
    if (pendingRows.isEmpty) return;
    final payload = pendingRows
        .map((row) => {
              'order_id': row['server_order_id'],
              'delivered_on': row['delivered_on'],
            })
        .toList();
    final pendingIds = pendingRows
        .map((row) => row['server_order_id'])
        .whereType<int>()
        .toList();
    try {
      await _apiService.markDelivered(payload);
      await offlineOrderDao.markDeliveredSynced(pendingIds);
    } catch (e) {
      if (!isPermanentFailure(e)) rethrow;
      // The server marks all or nothing, so one order it refuses (cancelled
      // meanwhile) would block the rest forever: send them one by one and
      // set aside only the refused ones.
      for (final p in payload) {
        final id = p['order_id'] as int;
        try {
          await _apiService.markDelivered([p]);
          await offlineOrderDao.markDeliveredSynced([id]);
        } catch (e2) {
          if (isPermanentFailure(e2)) await offlineOrderDao.markDeliveredRejected(id);
        }
      }
    }
  }

  @override
  Future<List<Order>> getOrderList(String companyId, [Map<String, dynamic> query = const {}]) {
    return _apiService.getOrderList(query);
  }

  @override
  Future<List<Order>> getEmployeeOrders(int empId) {
    return _apiService.getOrders();
  }

  @override
  Future<List<Order>> getCachedOrderList(String companyId) async {
    return offlineOrderDao.fetchCachedCompanyOrders(companyId);
  }

  @override
  Future<void> cacheOrderList(String companyId, List<Order> orders) async {
    await offlineOrderDao.replaceCachedCompanyOrders(companyId, orders);
  }
}
