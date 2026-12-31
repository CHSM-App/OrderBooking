

import 'package:order_booking_app/domain/models/orders.dart';

abstract class OrdersRepository {
  Future<dynamic> addProduct(Order order);
  Future<void> syncOfflineOrders();
  Future<List<Order>> getAllOrders(int empId);
  Future<void> syncServerOrdersToLocal(int empId);

  /// Query: GET /api/orders filters and paging (limit, offset).
  Future<List<Order>> getOrderList(String companyId, [Map<String, dynamic> query = const {}]);
  Future<List<Order>> getCachedOrderList(String companyId);
  Future<void> cacheOrderList(String companyId, List<Order> orders);

  Future<List<Order>> getEmployeeOrders(int empId);

  Future<void> markDeliveredByLocalIds(
    List<String> localIds,
    List<int> serverIds, {
    DateTime? deliveredOn,
  });

  /// Admin: marks server orders delivered today, online (no offline queue).
  Future<void> markDeliveredNow(List<int> orderIds);

  /// Online only; the server refuses a delivered or invoiced order.
  Future<void> cancelOrder(int orderId, String reason);

  /// A queued order changes on the phone (sent with it); a synced one online, then here.
  Future<void> setDeliveryDate(Order order, String? date);

  /// Open orders to deliver from [today]: day -> shop names. [company]: the
  /// admin's, from the server; else this phone's own orders (offline too).
  Future<Map<String, List<String>>> deliveryDays(String today, {bool company = false});

  /// The shop's orders still to deliver, from the device (works offline).
  Future<List<Order>> openOrdersForShop(int shopId);

  /// Drops an order still waiting to sync, so it is never sent.
  Future<void> deleteQueued(String localOrderId);

  /// Completes when an order upload already running is done (now if none).
  Future<void> syncDone();
}
