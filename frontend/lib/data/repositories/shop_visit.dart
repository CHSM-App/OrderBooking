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
      // A run cut short (offline, app closed) left rows 'syncing'.
      await local.requeueSyncing();
      // A page at a time until none is left. A row is tried once per run;
      // one that waits (retries used up and counted in the sync list, or its
      // shop added offline not synced yet) is not fetched again.
      final tried = <int>{};
      while (true) {
        final rows = (await local.fetchPending(limit: 20 + tried.length))
            .where((r) => !tried.contains(r['id'] as int))
            .toList();
        if (rows.isEmpty) break;
        for (final row in rows) {
          final id = row['id'] as int;
          tried.add(id);
          final visit = VisitPayload.fromJson(jsonDecode(row['payload']));
          if ((row['retry_count'] as int) >= 5 || (visit.shopId ?? 0) == 0) continue;

          try {
            await local.markSyncing(id);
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
            // Only a rejection counts as a try; offline/5xx go back to
            // pending (never lost) and the rest waits for the next sync.
            if (isPermanentFailure(e)) {
              await local.incrementRetry(id);
            } else {
              await local.markPending(id);
              return;
            }
          }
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
