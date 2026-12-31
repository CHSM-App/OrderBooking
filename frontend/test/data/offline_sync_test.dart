// Nothing taken offline is lost: a visit or order at a shop added offline
// waits for the shop's server id, then takes it; a visit cut off mid-send
// goes back in the queue; checkout and logout see what is left.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/offline_order_dao.dart';
import 'package:order_booking_app/data/local/offline_visit_dao.dart';
import 'package:order_booking_app/data/local/shop_dao.dart';
import 'package:order_booking_app/data/repositories/shop_visit.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/models/visite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _company = 'CSYNCTEST';

/// The server: visits fail as if the network dropped.
class _OfflineApi extends Fake implements ApiService {
  @override
  Future<dynamic> addLocation(VisitPayload visit) async =>
      throw DioException(requestOptions: RequestOptions(path: 'api/visits'), type: DioExceptionType.connectionError);
}

Future<Map<String, Object?>> _visit(String localId) async =>
    (await (await AppDatabase.database).query('offline_visits', where: 'local_id = ?', whereArgs: [localId])).single;

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // Its own database file: the other DB tests run at the same time.
    await databaseFactory.setDatabasesPath(Directory.systemTemp.createTempSync('offline_sync_test').path);
  });

  setUp(() async {
    final db = await AppDatabase.database;
    await db.delete('offline_order_items', where: "local_order_id LIKE 'sync-test-%'");
    await db.delete('offline_orders', where: 'company_id = ?', whereArgs: [_company]);
    await db.delete('shops', where: 'company_id = ?', whereArgs: [_company]);
    await db.delete('offline_visits', where: "local_id LIKE 'sync-test-%'");
  });

  test('a visit and an order at a shop added offline wait for it, then take its server id', () async {
    final before = await AppDatabase.pendingSync();
    int added(Map<String, int> now, String k) => (now[k] ?? 0) - (before[k] ?? 0);

    await ShopDao().insertOrUpdate(ShopDetails(
        localId: 'sync-test-shop', companyId: _company, shopName: 'New Shop', type: 1, syncAction: 'create'));
    await OfflineOrderDao().insertOrder(Order(
      localOrderId: 'sync-test-order',
      employeeId: 1,
      shopId: 0,
      shopLocalId: 'sync-test-shop',
      orderDate: '2026-12-30T10:00:00',
      companyId: _company,
      deliveryDate: '2027-01-02',
      items: [OrderItem(productId: 1, productUnit: 'g', price: 10, quantity: 2)],
    ));
    await OfflineVisitDao().insert(VisitPayload(
        localId: 'sync-test-visit', shopId: 0, shopLocalId: 'sync-test-shop', punchIn: '2026-12-30T10:00:00', capturedAt: DateTime.now()));

    final pending = await AppDatabase.pendingSync();
    expect([added(pending, 'shops'), added(pending, 'orders'), added(pending, 'visits')], [1, 1, 1]);
    expect(await ShopDao().hasPendingWork('sync-test-shop'), isTrue);
    // Not sent while the shop has no server id (it would be refused).
    expect((await OfflineOrderDao().fetchPendingOrders()).where((r) => r['local_order_id'] == 'sync-test-order'), isEmpty);

    await ShopDao().markSynced('sync-test-shop', 987654);
    await ShopDao().remapPending();

    final order = (await OfflineOrderDao().fetchPendingOrders()).singleWhere((r) => r['local_order_id'] == 'sync-test-order');
    expect(order['shop_id'], 987654);
    expect(order['delivery_date'], '2027-01-02');
    expect(jsonDecode((await _visit('sync-test-visit'))['payload'] as String)['shop_id'], 987654);
    expect(added(await AppDatabase.pendingSync(), 'shops'), 0);
  });

  test('a visit cut off mid-send goes back to pending, never stuck in syncing', () async {
    await OfflineVisitDao().insert(
        VisitPayload(localId: 'sync-test-v2', shopId: 5, punchIn: '2026-12-30T10:00:00', capturedAt: DateTime.now()));
    final dao = OfflineVisitDao();
    // A run killed after marking it (the app closed).
    await dao.markSyncing((await _visit('sync-test-v2'))['id'] as int);

    await VisitImpl(local: dao, apiService: _OfflineApi()).syncOfflineVisits();

    final row = await _visit('sync-test-v2');
    expect(row['status'], 'pending');
    expect(row['retry_count'], 0, reason: 'offline is not a refusal');
  });
}
