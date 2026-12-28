import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:sqflite/sqflite.dart';

/// The device's orders: ones waiting to sync (status 'pending'), and copies
/// of the server's ('synced'). One mapping between an [Order] and its rows,
/// used by every write and read below.
class OfflineOrderDao {
  Map<String, Object?> _orderRow(Order o, {required String localId, int? serverOrderId, required String syncStatus}) => {
        'local_order_id': localId,
        'server_order_id': serverOrderId ?? o.serverOrderId,
        'employee_id': o.employeeId,
        'shop_id': o.shopId,
        'shop_name': o.shopNamep,
        'emp_name': o.empName,
        'address': o.address,
        'owner_name': o.ownerName,
        'mobile_no': o.mobileNo,
        'order_date': o.orderDate,
        'total_price': o.totalPrice,
        'company_id': o.companyId,
        'status': syncStatus,
        'is_delivered': o.isDelivered ?? 0,
        'notes': o.notes,
        'discount_pct': o.discountPct,
        'discount_amount': o.discountAmount,
        'subtotal': o.subtotal,
        'discount_total': o.discountTotal,
        'tax_amount': o.taxAmount,
        'order_status': o.status,
        'cancel_reason': o.cancelReason,
        'invoice_id': o.invoiceId,
        'paid_amount': o.paidAmount,
        'price_list_id': o.priceListId,
        'created_at': DateTime.now().toIso8601String(),
      };

  Map<String, Object?> _itemRow(String localId, OrderItem i) => {
        'local_order_id': localId,
        'product_id': i.productId,
        'product_name': i.productName,
        'sub_item_id': i.subItemId,
        'product_unit': i.productUnit,
        'price': i.price,
        'quantity': i.quantity,
        'total_price': i.totalPrice,
        'measuring_unit': i.measuringUnit,
        'loose_qty': i.looseQty,
        'qty_per_box': i.qtyPerBox,
        'discount_pct': i.discountPct,
        'discount_amount': i.discountAmount,
        'discount_total': i.discountTotal,
        'tax_rate': i.taxRate,
        'tax_amount': i.taxAmount,
        'order_item_id': i.orderItemId,
        'scheme_id': i.schemeId,
      };

  /// An order taken on this device, queued until it syncs.
  Future<void> insertOrder(Order order) async {
    final db = await AppDatabase.database;
    final batch = db.batch();
    batch.insert('offline_orders', _orderRow(order, localId: order.localOrderId!, syncStatus: 'pending'));
    for (final item in order.items) {
      batch.insert('offline_order_items', _itemRow(order.localOrderId!, item));
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> fetchPendingOrders() async {
    final db = await AppDatabase.database;
    return db.query(
      'offline_orders',
      where: 'status = ?',
      whereArgs: ['pending'],
      orderBy: 'created_at ASC',
    );
  }

  Future<void> markSynced(String localOrderId, int serverOrderId) async {
    final db = await AppDatabase.database;
    await db.update(
      'offline_orders',
      {'server_order_id': serverOrderId, 'status': 'synced'},
      where: 'local_order_id = ?',
      whereArgs: [localOrderId],
    );
  }

  Future<void> incrementRetry(String localOrderId) async {
    final db = await AppDatabase.database;
    await db.rawUpdate(
      '''
      UPDATE offline_orders
      SET retry_count = retry_count + 1
      WHERE local_order_id = ?
    ''',
      [localOrderId],
    );
  }

  /// Every order on the device, newest first, with its lines.
  Future<List<Order>> fetchAllOrders() async {
    final db = await AppDatabase.database;
    return mapOrders(await db.query('offline_orders', orderBy: 'created_at DESC'));
  }

  /// This shop's orders still to deliver, oldest first: booked, or waiting
  /// to sync (e.g. items held for the next visit). The device's copy, so it
  /// works offline; invoiced, cancelled and waiting-approval ones are out.
  Future<List<Order>> openOrdersForShop(int shopId) async {
    final db = await AppDatabase.database;
    return mapOrders(await db.query(
      'offline_orders',
      where: "shop_id = ? AND IFNULL(is_delivered, 0) = 0 AND (order_status IS NULL OR order_status = 'booked')",
      whereArgs: [shopId],
      orderBy: 'created_at ASC',
    ));
  }

  /// A queued order that will never be sent (a van sale delivered its held
  /// items): it and its lines leave the device. Synced orders are untouched.
  Future<void> deleteQueued(String localOrderId) async {
    final db = await AppDatabase.database;
    await db.transaction((txn) async {
      final n = await txn.delete('offline_orders',
          where: 'local_order_id = ? AND status = ?', whereArgs: [localOrderId, 'pending']);
      if (n > 0) await txn.delete('offline_order_items', where: 'local_order_id = ?', whereArgs: [localOrderId]);
    });
  }

  /// The server's orders into the device's copy, in one batch. One the device
  /// already has takes what the server may have changed: its status
  /// (delivered, cancelled) and the totals it priced. A new one is inserted
  /// with its lines (localOrderId `server-$id`).
  Future<void> mergeServerOrders(List<Order> orders) async {
    final db = await AppDatabase.database;
    final have = {
      for (final r in await db.query('offline_orders', columns: ['server_order_id'], where: 'server_order_id IS NOT NULL'))
        r['server_order_id'] as int,
    };
    final batch = db.batch();
    for (final o in orders) {
      final serverOrderId = o.serverOrderId;
      if (serverOrderId == null) continue;
      if (have.contains(serverOrderId)) {
        batch.update(
          'offline_orders',
          {
            'is_delivered': o.isDelivered ?? 0,
            'order_status': o.status,
            'cancel_reason': o.cancelReason,
            'invoice_id': o.invoiceId,
            'paid_amount': o.paidAmount,
            'total_price': o.totalPrice,
            'subtotal': o.subtotal,
            'discount_total': o.discountTotal,
            'tax_amount': o.taxAmount,
            'price_list_id': o.priceListId,
          },
          where: 'server_order_id = ?',
          whereArgs: [serverOrderId],
        );
        continue;
      }
      final localId = 'server-$serverOrderId';
      batch.insert('offline_orders', _orderRow(o, localId: localId, serverOrderId: serverOrderId, syncStatus: 'synced'),
          conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final item in o.items) {
        batch.insert('offline_order_items', _itemRow(localId, item), conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    await batch.commit(noResult: true);
  }

  Future<List<Order>> fetchCachedCompanyOrders(String companyId) async {
    final db = await AppDatabase.database;
    final rows = await db.query(
      'offline_orders',
      where: 'company_id = ? AND status = ?',
      whereArgs: [companyId, 'synced'],
      orderBy: 'order_date DESC',
    );
    return mapOrders(rows);
  }

  Future<void> replaceCachedCompanyOrders(
    String companyId,
    List<Order> orders,
  ) async {
    final db = await AppDatabase.database;
    await db.transaction((txn) async {
      // The cached orders' lines in one statement (was one delete per order).
      await txn.delete(
        'offline_order_items',
        where: 'local_order_id IN (SELECT local_order_id FROM offline_orders '
            'WHERE company_id = ? AND status = ? AND local_order_id LIKE ?)',
        whereArgs: [companyId, 'synced', 'server-%'],
      );

      await txn.delete(
        'offline_orders',
        where: 'company_id = ? AND status = ? AND local_order_id LIKE ?',
        whereArgs: [companyId, 'synced', 'server-%'],
      );

      final batch = txn.batch();
      for (final o in orders) {
        final serverOrderId = o.serverOrderId;
        if (serverOrderId == null) continue;
        final localId = 'server-$serverOrderId';
        batch.insert('offline_orders', {
          ..._orderRow(o, localId: localId, syncStatus: 'synced'),
          'company_id': o.companyId ?? companyId,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        for (final item in o.items) {
          batch.insert('offline_order_items', _itemRow(localId, item), conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      await batch.commit(noResult: true);
    });
  }

  /// Rows of offline_orders -> orders with their lines. The lines come in
  /// one query per 500 orders (not one per order), grouped here.
  Future<List<Order>> mapOrders(List<Map<String, dynamic>> rows) async {
    final db = await AppDatabase.database;
    final ids = [for (final r in rows) r['local_order_id'] as String];
    final linesOf = <String, List<Map<String, dynamic>>>{};
    for (var i = 0; i < ids.length; i += 500) { // under SQLite's 999 bound parameters
      final chunk = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      final lines = await db.query('offline_order_items',
          where: 'local_order_id IN (${List.filled(chunk.length, '?').join(',')})', whereArgs: chunk, orderBy: 'rowid');
      for (final l in lines) {
        (linesOf[l['local_order_id'] as String] ??= []).add(l);
      }
    }
    final result = <Order>[];
    for (final row in rows) {
      final localOrderId = row['local_order_id'] as String;
      final itemRows = linesOf[localOrderId] ?? const <Map<String, dynamic>>[];
      result.add(
        Order(
          localOrderId: localOrderId,
          serverOrderId: row['server_order_id'] as int?,
          employeeId: row['employee_id'] as int,
          shopId: row['shop_id'] as int,
          shopNamep: row['shop_name'] as String?,
          empName: row['emp_name'] as String?,
          address: row['address'] as String?,
          ownerName: row['owner_name'] as String?,
          mobileNo: row['mobile_no'] as String?,
          orderDate: row['order_date'] as String,
          items: itemRows.map(_mapRowToOrderItem).toList(),
          totalPrice: (row['total_price'] as num).toDouble(),
          companyId: row['company_id'] as String?,
          isDelivered: row['is_delivered'] as int?,
          notes: row['notes'] as String?,
          discountPct: (row['discount_pct'] as num?)?.toDouble() ?? 0,
          discountAmount: (row['discount_amount'] as num?)?.toDouble() ?? 0,
          subtotal: (row['subtotal'] as num?)?.toDouble(),
          discountTotal: (row['discount_total'] as num?)?.toDouble(),
          taxAmount: (row['tax_amount'] as num?)?.toDouble(),
          status: row['order_status'] as String?,
          cancelReason: row['cancel_reason'] as String?,
          invoiceId: row['invoice_id'] as int?,
          paidAmount: (row['paid_amount'] as num?)?.toDouble(),
          priceListId: row['price_list_id'] as int?,
        ),
      );
    }
    return result;
  }

  OrderItem _mapRowToOrderItem(Map<String, dynamic> row) {
    return OrderItem(
      productId: row['product_id'] as int,
      productName: row['product_name'] as String?,
      subItemId: row['sub_item_id'] as int?,
      productUnit: (row['product_unit'] as String?) ?? '',
      price: (row['price'] as num).toDouble(),
      quantity: row['quantity'] as int,
      totalPrice: (row['total_price'] as num).toDouble(),
      measuringUnit: row['measuring_unit'] as String?,
      looseQty: (row['loose_qty'] as int?) ?? 0,
      qtyPerBox: row['qty_per_box'] as int?,
      discountPct: (row['discount_pct'] as num?)?.toDouble() ?? 0,
      discountAmount: (row['discount_amount'] as num?)?.toDouble() ?? 0,
      discountTotal: (row['discount_total'] as num?)?.toDouble(),
      taxRate: (row['tax_rate'] as num?)?.toDouble(),
      taxAmount: (row['tax_amount'] as num?)?.toDouble(),
      orderItemId: row['order_item_id'] as int?,
      schemeId: row['scheme_id'] as int?,
    );
  }

  Future<void> markDeliveredByLocalIds(List<String> localOrderIds) async {
    if (localOrderIds.isEmpty) return;
    final db = await AppDatabase.database;
    final placeholders = List.filled(localOrderIds.length, '?').join(',');
    await db.rawUpdate('''
      UPDATE offline_orders
      SET is_delivered = 1
      WHERE local_order_id IN ($placeholders)
    ''', localOrderIds);
  }

  Future<void> insertDeliveredOrders(
    List<int> serverOrderIds, {
    String status = 'pending',
    DateTime? deliveredOn,
  }) async {
    if (serverOrderIds.isEmpty) return;
    final db = await AppDatabase.database;
    final day = deliveredOn ?? DateTime.now();
    final dateOnly = DateTime(day.year, day.month, day.day).toIso8601String();

    final batch = db.batch();
    for (final serverId in serverOrderIds) {
      batch.insert('delivered_orders', {
        'server_order_id': serverId ,
        'status': status,
        'delivered_on': dateOnly,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  Future<List<int>> fetchPendingDeliveredServerIds() async {
    final db = await AppDatabase.database;
    final rows = await db.query(
      'delivered_orders',
      columns: ['server_order_id'],
      where: 'status = ?',
      whereArgs: ['pending'],
    );
    return rows
        .map((r) => r['server_order_id'])
        .whereType<int>()
        .toList();
  }

  Future<List<Map<String, dynamic>>> fetchPendingDeliveredOrders() async {
    final db = await AppDatabase.database;
    return db.query(
      'delivered_orders',
      columns: ['server_order_id', 'delivered_on'],
      where: 'status = ?',
      whereArgs: ['pending'],
    );
  }

  /// The server refused this delivery (e.g. the order was cancelled): stop
  /// retrying it, and undo the device's "delivered" mark.
  Future<void> markDeliveredRejected(int serverOrderId) async {
    final db = await AppDatabase.database;
    await db.update('delivered_orders', {'status': 'rejected'},
        where: 'server_order_id = ?', whereArgs: [serverOrderId]);
    await db.update('offline_orders', {'is_delivered': 0},
        where: 'server_order_id = ?', whereArgs: [serverOrderId]);
  }

  Future<void> markDeliveredSynced(List<int> serverOrderIds) async {
    if (serverOrderIds.isEmpty) return;
    final db = await AppDatabase.database;
    final placeholders = List.filled(serverOrderIds.length, '?').join(',');
    await db.rawUpdate(
      '''
      UPDATE delivered_orders
      SET status = ?
      WHERE server_order_id IN ($placeholders)
    ''',
      ['synced', ...serverOrderIds],
    );
  }
}
