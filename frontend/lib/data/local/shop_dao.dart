import 'dart:convert';

import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/shop_details.dart';

class ShopDao {
  Future<void> insertOrUpdate(ShopDetails shop) async {
    final db = await AppDatabase.database;

    await db.insert('shops', {
      'local_id': shop.localId,
      'server_id': shop.shopId,
      'shop_name': shop.shopName,
      'owner_name': shop.ownerName,
      'address': shop.address,
      'mobile_no': shop.mobileNo,
      'email': shop.email,
      'region_id': shop.regionId,
      'created_by': shop.createdBy,
      'latitude': shop.latitude,
      'longitude': shop.longitude,
      'shop_selfie': shop.shopSelfie,
      'company_id': shop.companyId,
            'type': shop.type,
      'gstin': shop.gstin,
      'pincode': shop.pincode,
      'whatsapp_no': shop.whatsappNo,
      'fssai_no': shop.fssaiNo,
      'licence_no': shop.licenceNo,
      'price_list_id': shop.priceListId,
      'distributor_id': shop.distributorId,
      'is_synced': shop.isSynced ? 1 : 0,
      'is_deleted': shop.isDeleted ?? false ? 1 : 0,

      'sync_action': shop.syncAction,
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ShopDetails>> getAll(int type) async {
    final db = await AppDatabase.database;

    final rows = await db.query(
      'shops',
      where: 'is_deleted = 0 AND type = ?',
      whereArgs: [type],
      orderBy: 'shop_name',
    );

    return rows.map(_mapToShop).toList();
  }

  Future<List<ShopDetails>> getUnsynced() async {
    final db = await AppDatabase.database;

    final rows = await db.query('shops', where: 'is_synced = 0');

    return rows.map(_mapToShop).toList();
  }

  Future<void> markSynced(String localId, int serverId) async {
    final db = await AppDatabase.database;

    await db.update(
      'shops',
      {'server_id': serverId, 'is_synced': 1, 'sync_action': null, 'sync_error': null},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Why the server refused this shop (shown in the sync list until fixed).
  Future<void> setSyncError(String localId, String error) async {
    final db = await AppDatabase.database;
    await db.update('shops', {'sync_error': error}, where: 'local_id = ?', whereArgs: [localId]);
  }

  /// Queued visits and orders taken at a shop added offline carry its
  /// local id and shop 0; once the shop has a server id they take it.
  static Future<void> remapIn(DatabaseExecutor db) async {
    await db.rawUpdate('''
      UPDATE offline_orders SET shop_id = (SELECT s.server_id FROM shops s WHERE s.local_id = offline_orders.shop_local_id)
      WHERE IFNULL(shop_id, 0) = 0 AND shop_local_id IS NOT NULL
        AND EXISTS (SELECT 1 FROM shops s WHERE s.local_id = offline_orders.shop_local_id AND s.server_id IS NOT NULL)''');
    final ids = {
      for (final r in await db.query('shops', columns: ['local_id', 'server_id'], where: 'server_id IS NOT NULL'))
        r['local_id'] as String: r['server_id'] as int,
    };
    final visits = await db.query('offline_visits', where: "status IN ('pending', 'syncing') AND payload LIKE '%shop_local_id%'");
    for (final v in visits) {
      final payload = jsonDecode(v['payload'] as String) as Map<String, dynamic>;
      final serverId = ids[payload['shop_local_id']];
      if ((payload['shop_id'] ?? 0) != 0 || serverId == null) continue;
      payload['shop_id'] = serverId;
      await db.update('offline_visits', {'payload': jsonEncode(payload)}, where: 'id = ?', whereArgs: [v['id']]);
    }
  }

  Future<void> remapPending() async => remapIn(await AppDatabase.database);

  /// Visits or orders still queued for this (not uploaded) shop.
  Future<bool> hasPendingWork(String localId) async {
    final db = await AppDatabase.database;
    final r = await db.rawQuery('''
      SELECT (SELECT COUNT(*) FROM offline_orders WHERE shop_local_id = ?1 AND status = 'pending')
           + (SELECT COUNT(*) FROM offline_visits WHERE status IN ('pending', 'syncing') AND payload LIKE ?2) AS n''',
        [localId, '%"shop_local_id":"$localId"%']);
    return (Sqflite.firstIntValue(r) ?? 0) > 0;
  }

  Future<void> clearSelfie(String localId) async {
    final db = await AppDatabase.database;
    await db.update(
      'shops',
      {'shop_selfie': null},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  Future<void> markDeletedSynced(String localId) async {
    final db = await AppDatabase.database;

    await db.delete('shops', where: 'local_id = ?', whereArgs: [localId]);
  }

  /// Refreshes what the admin may have changed on the server (details, GSTIN,
  /// price list) on an already-synced shop. A shop with a pending local
  /// change is left alone.
  Future<void> refreshFromServer(ShopDetails shop) async {
    final db = await AppDatabase.database;
    await db.update(
      'shops',
      {
        'shop_name': shop.shopName,
        'owner_name': shop.ownerName,
        'address': shop.address,
        'mobile_no': shop.mobileNo,
        'gstin': shop.gstin,
        'pincode': shop.pincode,
        'whatsapp_no': shop.whatsappNo,
        'fssai_no': shop.fssaiNo,
        'licence_no': shop.licenceNo,
        'price_list_id': shop.priceListId,
        'distributor_id': shop.distributorId,
      },
      where: 'server_id = ? AND is_synced = 1',
      whereArgs: [shop.shopId],
    );
  }

  Future<bool> existsByServerId(int serverId) async {
    final db = await AppDatabase.database;

    final res = await db.query(
      'shops',
      where: 'server_id = ?',
      whereArgs: [serverId],
    );

    return res.isNotEmpty;
  }

  ShopDetails _mapToShop(Map<String, dynamic> row) {
    return ShopDetails(
      localId: row['local_id'],
      shopId: row['server_id'],
      shopName: row['shop_name'],
      ownerName: row['owner_name'],
      address: row['address'],
      mobileNo: row['mobile_no'],
      email: row['email'],
      regionId: row['region_id'],
      createdBy: row['created_by'],
      latitude: row['latitude'],
      longitude: row['longitude'],
      shopSelfie: row['shop_selfie'],
      companyId: row['company_id'],
          type: row['type'],
      gstin: row['gstin'],
      pincode: row['pincode'],
      whatsappNo: row['whatsapp_no'],
      fssaiNo: row['fssai_no'],
      licenceNo: row['licence_no'],
      priceListId: row['price_list_id'],
      distributorId: row['distributor_id'] as int?,
      isSynced: row['is_synced'] == 1,
      isDeleted: row['is_deleted'] == 1,
  
      syncAction: row['sync_action'],
      syncError: row['sync_error'] as String?,
      updatedAt: DateTime.parse(row['updated_at']),
    );
  }
}
