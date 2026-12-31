import 'dart:io';

import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/domain/repository/reports_repo.dart';

class ReportsImpl implements ReportsRepository {
  final ApiService api;
  ReportsImpl(this.api);

  Map<String, dynamic> _map(dynamic res) => Map<String, dynamic>.from(res as Map);

  @override
  Future<Map<String, dynamic>> dashboard() async => _map(await api.getDashboard());

  @override
  Future<Map<String, dynamic>> sales(String by, String from, String to) async =>
      _map(await api.getSalesReport({'by': by, 'from': from, 'to': to}));

  @override
  Future<Map<String, dynamic>> collections(String from, String to) async =>
      _map(await api.getCollectionsReport({'from': from, 'to': to}));

  @override
  Future<Map<String, dynamic>> profit(String from, String to) async => _map(await api.getProfitReport({'from': from, 'to': to}));

  @override
  Future<Map<String, dynamic>> gstPack(String month) async => _map(await api.getGstPack(month));

  @override
  Future<Map<String, dynamic>> gstr2b(String month, Map<String, dynamic> portalJson) async =>
      _map(await api.reconcileGstr2b(month, portalJson));

  @override
  Future<List<dynamic>> audit({String? entity, String? from, String? to}) async => (await api.getAudit({
        if (entity != null && entity.isNotEmpty) 'entity': entity,
        if (from != null) 'from': from,
        if (to != null) 'to': to,
      })) as List;

  @override
  Future<List<dynamic>> expenses(Map<String, dynamic> query) async => (await api.getExpenses(query)) as List;

  @override
  Future<Map<String, dynamic>> travelAllowance(String date) async => _map(await api.getTravelAllowance(date));

  @override
  Future<void> claimExpense({
    required String date,
    required String type,
    double? amount,
    String? description,
    required String clientClaimId,
    File? bill,
  }) =>
      api.createExpense(date, type, amount?.toStringAsFixed(2), description, clientClaimId, bill);

  @override
  Future<void> decideExpense(int claimId, String status, {String? note}) =>
      api.decideExpense(claimId, {'status': status, if (note != null && note.isNotEmpty) 'note': note});

  @override
  Future<Map<String, dynamic>> dailyExpenses({required bool office, String? from}) async =>
      _map(await api.getDailyExpenses(office ? 'office' : 'mine', {'from': ?from}));

  @override
  Future<void> addDailyExpense({required bool office, required String title, required double amount, required String clientId}) =>
      api.addDailyExpense(office ? 'office' : 'mine', {'title': title, 'amount': amount.toStringAsFixed(2), 'client_id': clientId});
}
