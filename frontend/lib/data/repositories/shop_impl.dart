import 'dart:io';
import 'package:flutter/rendering.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/shop_dao.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/repository/shop_repo.dart';
import 'package:uuid/uuid.dart';

class ShopImpl implements ShopRepository {
  final ApiService apiService;
  final ShopDao local;

  ShopImpl(this.apiService, this.local);

  // 🔹 CREATE
  @override
  Future<void> addShop(ShopDetails shop) async {
    final newShop = shop.copyWith(
      localId: shop.localId ?? const Uuid().v4(),
      isSynced: false,
      syncAction: 'create',
      isDeleted: false,
    );

    await local.insertOrUpdate(newShop);
  }

  // 🔹 UPDATE. A shop added on this phone and not uploaded yet is edited
  // here and goes up as edited; otherwise online (the server keeps an SO's
  // hands off pricing and credit), then the cached copy.
  @override
  Future<void> updateShop(ShopDetails shop) async {
    if ((shop.shopId ?? 0) == 0) {
      await local.insertOrUpdate(shop.copyWith(isSynced: false, syncAction: shop.syncAction ?? 'create'));
      return;
    }
    await apiService.updateShop(shop.shopId!, {
      'shop_name': shop.shopName,
      'owner_name': shop.ownerName,
      'address': shop.address,
      'mobile_no': shop.mobileNo,
      'email': shop.email,
      'region_id': shop.regionId,
      'gstin': shop.gstin,
      'pincode': shop.pincode,
      'whatsapp_no': shop.whatsappNo,
      'fssai_no': shop.fssaiNo,
      'licence_no': shop.licenceNo,
      'credit_limit': shop.creditLimit,
      'opening_balance': shop.openingBalance,
      'opening_balance_date': shop.openingBalanceDate,
      'price_list_id': shop.priceListId,
    });
    await local.refreshFromServer(shop);
  }

  // 🔹 DELETE (Soft delete). One never uploaded just goes, unless visits or
  // orders taken there wait for it (they would never sync).
  Future<void> deleteShop(ShopDetails shop) async {
    if ((shop.shopId ?? 0) == 0) {
      if (await local.hasPendingWork(shop.localId!)) {
        throw StateError('Visits or orders for this shop are waiting to sync. Go online to sync them first.');
      }
      await local.markDeletedSynced(shop.localId!);
      return;
    }
    final deleted = shop.copyWith(
      isSynced: false,
      isDeleted: true,
      syncAction: 'delete',
    );

    await local.insertOrUpdate(deleted);
  }

  // 🔹 Sync Local → Server
  Future<void> syncLocalToServer() async {
    final unsynced = await local.getUnsynced();

    for (final shop in unsynced) {
      try {
        if (shop.syncAction == 'create') {
          final response = await apiService.addShopDetails(
            shop.localId,
            shop.shopName,
            shop.ownerName,
            shop.address,
            shop.mobileNo,
            shop.email,
            shop.regionId,
            shop.latitude,
            shop.longitude,
            shop.type,
            shop.gstin,
            shop.pincode,
            shop.whatsappNo,
            shop.fssaiNo,
            shop.licenceNo,
            _fileFromPath(shop.shopSelfie),
          );

          final serverId = response['shop_id'] as int;

          await _deleteLocalSelfieIfAny(shop);
          await local.clearSelfie(shop.localId!);
          await local.markSynced(shop.localId!, serverId);
        } else if (shop.syncAction == 'delete') {
          await _deleteLocalSelfieIfAny(shop);
          await apiService.deleteShop(shop.shopId!);

          await local.markDeletedSynced(shop.localId!);
        }
      } catch (e) {
        // Kept queued either way. A refusal (e.g. a bad GSTIN) is shown in
        // the sync list so it can be fixed with Edit; offline just waits.
        debugPrint("Shop sync failed: $e");
        if (isPermanentFailure(e)) await local.setSyncError(shop.localId!, errorMessage(e));
      }
    }
    // Visits and orders taken at a shop while it waited now point at its
    // server id (every run: also after a crash between the steps).
    await local.remapPending();
  }

  Future<void> _deleteLocalSelfieIfAny(ShopDetails shop) async {
    final path = shop.shopSelfie;
    if (path == null || path.isEmpty) return;

    try {
      final file = File(path);
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore delete failures to avoid blocking sync.
    }
  }

  File? _fileFromPath(String? path) {
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    return file.existsSync() ? file : null;
  }

  // 🔹 Sync Server → Local
  Future<void> syncServerToLocal(String companyId, int regionId,int type) async {
    try {
      final serverShops = await apiService.getEmpShopList(regionId, type);

      for (final shop in serverShops) {
        final exists = await local.existsByServerId(shop.shopId!);

        if (exists) {
          await local.refreshFromServer(shop);
        } else {
          final selfiePath = shop.shopSelfie;
          final selfieExists =
              selfiePath != null && File(selfiePath).existsSync();

          await local.insertOrUpdate(
            shop.copyWith(
              localId: const Uuid().v4(),
              isSynced: true,
              syncAction: null,
              shopSelfie: selfieExists ? selfiePath : null,
              isDeleted: false,
            ),
          );
        }
      }
    } catch (e) {
      debugPrint("Server → Local shop sync failed");
    }
  }

  @override
  Future<List<ShopDetails>> getEmpShopList(
    String companyId,
    int regionId,
    int type
  ) async {
    await syncLocalToServer();
    await syncServerToLocal(companyId, regionId,type);
    return cachedEmpShops(regionId, type);
  }

  // The cache keeps every region the user has worked; show the current one.
  @override
  Future<List<ShopDetails>> cachedEmpShops(int regionId, int type) async {
    final shops = await local.getAll(type);
    return shops.where((s) => s.regionId == null || s.regionId == regionId).toList();
  }

  Future<List<ShopDetails>> getShopList(String companyId) async {
    return await apiService.getShopList();
  }
}
