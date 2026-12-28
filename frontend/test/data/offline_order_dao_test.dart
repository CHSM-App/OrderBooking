import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:order_booking_app/data/local/offline_order_dao.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _company = 'CDAOTEST';

Order _order(int id, {int lines = 1, String? status}) => Order(
      serverOrderId: id,
      employeeId: 1,
      shopId: 7,
      orderDate: '2026-12-01T10:00:00',
      companyId: _company,
      status: status,
      items: [for (var i = 0; i < lines; i++) OrderItem(productId: i + 1, productUnit: 'g', price: 10, quantity: i + 1)],
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final db = await AppDatabase.database;
    await db.delete('offline_order_items',
        where: 'local_order_id IN (SELECT local_order_id FROM offline_orders WHERE company_id = ?)', whereArgs: [_company]);
    await db.delete('offline_orders', where: 'company_id = ?', whereArgs: [_company]);
  });

  test('server orders merge in one batch; each read order gets its own lines', () async {
    final dao = OfflineOrderDao();
    await dao.mergeServerOrders([_order(900001, lines: 3), _order(900002)]);
    // Already on the phone: the server's status is taken, the lines are not doubled.
    await dao.mergeServerOrders([_order(900001, lines: 3, status: 'delivered')]);

    final got = {for (final o in await dao.fetchCachedCompanyOrders(_company)) o.serverOrderId: o};
    expect(got.keys.toSet(), {900001, 900002});
    expect(got[900001]!.items.map((i) => i.quantity).toList(), [1, 2, 3]);
    expect(got[900001]!.status, 'delivered');
    expect(got[900002]!.items.length, 1);
  });

  test('more orders than one IN (...) chunk of lines', () async {
    final dao = OfflineOrderDao();
    await dao.mergeServerOrders([for (var i = 0; i < 520; i++) _order(900100 + i)]);
    final got = await dao.fetchCachedCompanyOrders(_company);
    expect(got.length, 520);
    expect(got.every((o) => o.items.length == 1), isTrue);
  });

  test('the price list and a line\'s scheme round-trip; a merge takes the server\'s list', () async {
    final dao = OfflineOrderDao();
    Order priced(int? listId) => Order(
          serverOrderId: 900003,
          employeeId: 1,
          shopId: 7,
          orderDate: '2026-12-01T10:00:00',
          companyId: _company,
          priceListId: listId,
          items: [
            OrderItem(productId: 1, productUnit: 'g', price: 10, quantity: 1),
            OrderItem(productId: 1, productUnit: 'g', price: 0, quantity: 1, schemeId: 5),
          ],
        );
    await dao.mergeServerOrders([priced(3)]);
    var o = (await dao.fetchCachedCompanyOrders(_company)).single;
    expect([o.priceListId, o.items[0].schemeId, o.items[1].schemeId, o.items[1].isFree], [3, null, 5, true]);

    await dao.mergeServerOrders([priced(null)]);
    o = (await dao.fetchCachedCompanyOrders(_company)).single;
    expect(o.priceListId, isNull);
  });

  test('replacing the admin cache drops the old orders and their lines', () async {
    final dao = OfflineOrderDao();
    await dao.mergeServerOrders([_order(900001, lines: 2)]);
    await dao.replaceCachedCompanyOrders(_company, [_order(900002)]);

    expect((await dao.fetchCachedCompanyOrders(_company)).map((o) => o.serverOrderId).toList(), [900002]);
    final db = await AppDatabase.database;
    expect(await db.query('offline_order_items', where: 'local_order_id = ?', whereArgs: ['server-900001']), isEmpty);
  });
}
