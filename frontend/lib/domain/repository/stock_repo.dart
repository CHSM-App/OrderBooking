import 'package:order_booking_app/domain/models/stock.dart';

/// Stock and purchases (FEATURE_PLAN Phase 5; admin, online). Screens read
/// it directly: there is no state to share between them.
abstract class StockRepository {
  Future<StockSummary> summary();
  Future<List<StockUnit>> low();
  Future<StockBook> book({required String from, required String to, int? subItemId});
  Future<List<StockBatch>> batches({int? subItemId, int? days});

  /// mode: opening | count | damage; qty in pieces.
  Future<void> adjust(int subItemId, String mode, int qty, {int? batchId, String? note});

  /// Van stock (migration 039): vans ever loaded, as
  /// { employee_id, emp_name, units, short, last_load } rows.
  Future<List<Map<String, dynamic>>> vans();
  /// One van's [date]: opening (left from earlier days), in, out, closing.
  Future<StockBook> vanBook(int empId, String date);
  /// mode: load | unload | count; [lines]: sub_item_id -> pieces.
  Future<void> vanMove(int empId, String mode, Map<int, int> lines, {String? note});

  Future<List<Purchase>> purchases(Map<String, dynamic> query);
  Future<List<String>> suppliers();
  Future<Purchase> purchase(int purchaseId);

  /// Creates (no [purchaseId]) or replaces a bill; returns its id.
  Future<int> savePurchase(Map<String, dynamic> body, {int? purchaseId});
  Future<void> deletePurchase(int purchaseId);
}
