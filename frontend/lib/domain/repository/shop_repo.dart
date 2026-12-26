import 'package:order_booking_app/domain/models/shop_details.dart';

abstract class ShopRepository {
  Future<void> addShop(ShopDetails shopDetails);
  /// Admin, online: replaces the shop's details and billing fields.
  Future<void> updateShop(ShopDetails shopDetails);
  Future<void> deleteShop(ShopDetails shopDetails);

  Future<List<ShopDetails>> getEmpShopList(String companyId, int regionID,int type);
  /// The device's copy for the region, without syncing (shown while one runs).
  Future<List<ShopDetails>> cachedEmpShops(int regionId, int type);
  Future<List<ShopDetails>> getShopList(String companyId);

  
}






