import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/repository/orders_repo.dart';

class OrderUsecase {
  final OrdersRepository ordersRepository;

  OrderUsecase(this.ordersRepository);
  Future<dynamic> addProduct(Order order) {
    return ordersRepository.addProduct(order);
  }

  Future<void> syncOfflineOrders() {
    return ordersRepository.syncOfflineOrders();
  }

  Future<List<Order>> getAllOrders(int empId) {
    return ordersRepository.getAllOrders(empId);
  }

  Future<void> syncServerOrdersToLocal(int empId) {
    return ordersRepository.syncServerOrdersToLocal(empId);
  }

  Future<List<Order>> getOrderList(String companyId, [Map<String, dynamic> query = const {}]) {
    return ordersRepository.getOrderList(companyId, query);
  }

  Future<List<Order>> getCachedOrderList(String companyId) {
    return ordersRepository.getCachedOrderList(companyId);
  }

  Future<void> cacheOrderList(String companyId, List<Order> orders) {
    return ordersRepository.cacheOrderList(companyId, orders);
  }

  Future<List<Order>> getEmployeeOrders(int empId) async {
    return ordersRepository.getEmployeeOrders(empId);
  }

  Future<void> markDeliveredByLocalIds(
    List<String> localIds,
    List<int> serverIds, {
    DateTime? deliveredOn,
  }) async {
    return ordersRepository.markDeliveredByLocalIds(
      localIds,
      serverIds,
      deliveredOn: deliveredOn,
    );
  }

  Future<void> markDeliveredNow(List<int> orderIds) =>
      ordersRepository.markDeliveredNow(orderIds);

  Future<void> cancelOrder(int orderId, String reason) => ordersRepository.cancelOrder(orderId, reason);
  Future<void> setDeliveryDate(Order order, String? date) => ordersRepository.setDeliveryDate(order, date);
  Future<Map<String, List<String>>> deliveryDays(String today, {bool company = false}) =>
      ordersRepository.deliveryDays(today, company: company);

  Future<List<Order>> openOrdersForShop(int shopId) => ordersRepository.openOrdersForShop(shopId);

  Future<void> deleteQueued(String localOrderId) => ordersRepository.deleteQueued(localOrderId);

  Future<void> syncDone() => ordersRepository.syncDone();
}
