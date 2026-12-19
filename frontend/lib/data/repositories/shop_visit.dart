import 'dart:convert';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/domain/repository/shop_visit.dart';
import 'package:order_booking_app/domain/models/employee_visit.dart';

import '../../domain/models/visite.dart';
import '../local/offline_visit_dao.dart';

class VisitImpl implements VisitRepository {
  final OfflineVisitDao local;
  final ApiService apiService;

  bool _isSyncing = false;

  VisitImpl({required this.local, required this.apiService});

  Future<void> saveVisitOffline(VisitPayload visit) async {
    await local.insert(visit);
    await syncOfflineVisits();
  }

  Future<void> syncOfflineVisits() async {
    if (_isSyncing) return;
    _isSyncing = true;

    try {
      final rows = await local.fetchPending();

      for (final row in rows) {
        final id = row['id'] as int;
        final retryCount = row['retry_count'] as int;

        if (retryCount >= 5) continue;

        try {
          await local.markSyncing(id);

          final visit = VisitPayload.fromJson(jsonDecode(row['payload']));

          final response = await apiService.addLocation(visit);
          
          if (response['success'] != true) {
            throw Exception('Failed to sync visit with id $id');
          }

          final serverLocationId = response['location_id'];
          if (serverLocationId is int) {
            await local.markSyncedWithServerId(id, serverLocationId);
          } else {
            await local.markSynced(id);
          }
        } catch (e) {
          // Retries are capped (retry_count >= 5 is skipped), so only count
          // real rejections; offline/5xx must never drop a visit.
          if (isPermanentFailure(e)) await local.incrementRetry(id);
        }
      }
    } finally {
      _isSyncing = false;
    }
  }

  @override
  Future<List<EmployeeVisit>> getEmployeeVisits(int empId) {
    return apiService.getEmployeeVisits(empId);
  }

  @override
  Future<void> purgeSyncedBeforeToday() {
    return local.purgeSyncedBeforeToday();
  }

  @override
  Future<int> countTodayVisits(int empId) async {
    try {
      final visits = await apiService.getEmployeeVisits(empId);
      await local.upsertSyncedFromServer(visits);
    } catch (e) {}
    return local.countTodayVisits();
  }
}
