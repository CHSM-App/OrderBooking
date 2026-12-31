import 'dart:io';

/// Reports, GST returns, the audit log and expense claims (FEATURE_PLAN
/// Phase 6; online). Report rows are tables, so they stay maps.
abstract class ReportsRepository {
  Future<Map<String, dynamic>> dashboard();

  /// by: day | month | region | employee | shop | product.
  Future<Map<String, dynamic>> sales(String by, String from, String to);
  Future<Map<String, dynamic>> collections(String from, String to);
  Future<Map<String, dynamic>> profit(String from, String to);

  /// month: YYYY-MM.
  Future<Map<String, dynamic>> gstPack(String month);
  Future<Map<String, dynamic>> gstr2b(String month, Map<String, dynamic> portalJson);

  Future<List<dynamic>> audit({String? entity, String? from, String? to});

  Future<List<dynamic>> expenses(Map<String, dynamic> query);
  Future<Map<String, dynamic>> travelAllowance(String date);

  /// [amount] is ignored for travel (the server works it out).
  Future<void> claimExpense({
    required String date,
    required String type,
    double? amount,
    String? description,
    required String clientClaimId,
    File? bill,
  });

  Future<void> decideExpense(int claimId, String status, {String? note});

  /// Daily expenses since [from] (YYYY-MM-DD), no approval. [office]: the
  /// owner's view, the company's; else a field user's own. { expenses,
  /// titles }: titles are the names used before, most used first.
  Future<Map<String, dynamic>> dailyExpenses({required bool office, String? from});

  /// For today. [clientId]: the same on a retry, so it is added once.
  Future<void> addDailyExpense({required bool office, required String title, required double amount, required String clientId});
}
