import 'package:flutter/foundation.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/product_dao.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/product_data.dart';
import 'package:order_booking_app/domain/repository/product_repo.dart';

class ProductImpl implements ProductRepository {
  final ApiService api;
  final ProductDao local;

  ProductImpl(this.api, this.local);

  @override
  Future<void> addOrUpdateProductOffline(Product product) async {
    await api.addOrUpdateProduct(product);
  }

  @override
  Future<List<Product>> getAllProducts(String companyId) async {
    await syncRemoteToLocal(companyId);
    return local.getAllProducts();
  }

    /// User-triggered delete
  Future<void> deleteSubProduct(List<int> subItemId) async {
     await api.deleteProductSubType(subItemId);
  }
  /// Server -> device copy (products with their units). Offline, the last
  /// copy stays.
  @override
  Future<void> syncRemoteToLocal(String companyId) async {
    try {
      await local.replaceAll(await api.fetchProductList());
    } catch (e) {
      debugPrint('Remote → Local product sync failed: $e');
    }
  }

  Future<List<ProductData>> productReport(String companyId) async {
    try {
      return await api.productReport();
    } catch (e) {
      rethrow;
    }
  }

}


