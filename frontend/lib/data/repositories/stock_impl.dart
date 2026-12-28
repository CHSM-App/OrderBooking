import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/domain/models/stock.dart';
import 'package:order_booking_app/domain/repository/stock_repo.dart';

class StockImpl implements StockRepository {
  final ApiService api;
  StockImpl(this.api);

  @override
  Future<StockSummary> summary() => api.getStock();

  @override
  Future<List<StockUnit>> low() => api.getLowStock();

  @override
  Future<StockBook> book({required String from, required String to, int? subItemId}) =>
      api.getStockBook({'from': from, 'to': to, if (subItemId != null) 'sub_item_id': subItemId});

  @override
  Future<List<StockBatch>> batches({int? subItemId, int? days}) =>
      api.getBatches({if (subItemId != null) 'sub_item_id': subItemId, if (days != null) 'days': days});

  @override
  Future<void> adjust(int subItemId, String mode, int qty, {int? batchId, String? note}) => api.adjustStock({
        'sub_item_id': subItemId,
        'mode': mode,
        'qty': qty,
        if (batchId != null) 'batch_id': batchId,
        if (note != null && note.isNotEmpty) 'note': note,
      });

  @override
  Future<List<Map<String, dynamic>>> vans() async =>
      [for (final v in (await api.getVans()) as List) Map<String, dynamic>.from(v as Map)];

  @override
  Future<StockBook> vanBook(int empId, String date) => api.getVanBook(empId, {'date': date});

  @override
  Future<void> vanMove(int empId, String mode, Map<int, int> lines, {String? note}) => api.moveVanStock(empId, {
        'mode': mode,
        'lines': [for (final e in lines.entries) {'sub_item_id': e.key, 'qty': e.value}],
        if (note != null && note.isNotEmpty) 'note': note,
      });

  @override
  Future<List<Purchase>> purchases(Map<String, dynamic> query) => api.getPurchases(query);

  @override
  Future<List<String>> suppliers() async =>
      [for (final s in (await api.getSuppliers()) as List) (s as Map)['supplier_name'] as String];

  @override
  Future<Purchase> purchase(int purchaseId) => api.getPurchase(purchaseId);

  @override
  Future<int> savePurchase(Map<String, dynamic> body, {int? purchaseId}) async {
    final res = purchaseId == null ? await api.createPurchase(body) : await api.updatePurchase(purchaseId, body);
    return (res as Map)['purchase_id'] as int;
  }

  @override
  Future<void> deletePurchase(int purchaseId) => api.deletePurchase(purchaseId);
}
