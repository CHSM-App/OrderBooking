import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/offline_region_dao.dart';

import 'package:order_booking_app/domain/models/region.dart';
import 'package:order_booking_app/domain/repository/region.dart';

class RegionImplOffline implements RegionRepooffline {
  final ApiService apiService;
  final OfflineRegionDao local;

  RegionImplOffline(this.apiService, this.local);

  @override
  Future<dynamic> addRegion(Region region) {
    final id = region.regionId;
    return id != null && id > 0 ? apiService.updateRegion(id, region) : apiService.addRegion(region);
  }

  Future<void> pullServerToLocal(String companyId) async {
    final serverRegions = await apiService.fetchRegionList();

    if (serverRegions.isEmpty) {
      await local.deleteRegionsNotIn([]);
      return;
    }

    final serverIds = serverRegions
        .map((r) => r.regionId)
        .whereType<int>()
        .toList();

    // 1️⃣ Upsert
    await local.upsertFromServer(serverRegions);

    // 2️⃣ Delete stale
    await local.deleteRegionsNotIn(serverIds);
  }

  @override
  Future<List<Region>> fetchRegionList(String companyId) async {
    try {
      await pullServerToLocal(companyId);
    } catch (e) {}
    final rows = await local.fetchAll();

    return rows.map((row) {
      return Region(
        localId: row['local_id'] as String?,
        regionId: row['server_id'] as int?,
        regionName: row['region_name'] as String?,
        pincode: row['pincode'] as String?,
        district: row['district'] as String?,
        state: row['state'] as String?,
        companyId: row['company_id'] as String?,
        createdBy: row['created_by'] as int?,
      );
    }).toList();
  }

  @override
  Future<Map<String, dynamic>> deleteRegion(
    int regionId,
    String companyId,
  ) async {
    // Keeps the screen's {status, message} contract; the API answers 409 when
    // the region still has shops or employees.
    try {
      final response = await apiService.deleteRegion(regionId);
      return {'status': 1, 'message': (response as Map)['message'] ?? 'Region deleted'};
    } catch (e) {
      return {'status': 0, 'message': errorMessage(e)};
    }
  }
}
