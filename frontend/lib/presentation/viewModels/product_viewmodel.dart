import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/product_data.dart';
import 'package:order_booking_app/domain/models/product_response.dart';
import 'package:order_booking_app/domain/usecase/product_usecase.dart';

class ProductState {
  final bool isLoading;
  final String? error;
  final AsyncValue<List<Product>>? productList;
  final AsyncValue<List<ProductData>>? productReport;

  const ProductState({
    this.isLoading = false,
    this.error,
    this.productList = const AsyncValue.loading(),
    this.productReport = const AsyncValue.loading(),
  });

  ProductState copyWith({
    bool? isLoading,
    String? error,
    AsyncValue<ProductResponse>? addUpdateResponse,
    AsyncValue<List<Product>>? productList,
    AsyncValue<List<ProductData>>? productReport,
  }) {
    return ProductState(
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
      productList: productList ?? this.productList,
      productReport: productReport ?? this.productReport,
    );
  }
}

class ProductViewModel extends StateNotifier<ProductState> {
  final ProductUsecase usecase;

  ProductViewModel(this.usecase) : super(const ProductState());

  /// Add or update a product (online). Throws with the server's reason.
  Future<void> addOrUpdateProduct(Product product) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      await usecase.addOrUpdateProduct(product);
      state = state.copyWith(isLoading: false);
    } catch (e, st) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
        addUpdateResponse: AsyncValue.error(e, st),
      );
      rethrow;
    }
  }

  /// Fetch Product List
  /// Products already on screen stay there while this refreshes them (the
  /// order form calls it on every open), and stay if the refresh fails.
  Future<void> fetchProductList(String companyId) async {
    final have = state.productList?.valueOrNull;
    state = state.copyWith(isLoading: have == null, error: null);
    try {
      final products = await usecase.getAllProducts(companyId);
      state = state.copyWith(
        isLoading: false,
        productList: AsyncValue.data(products),
      );
    } catch (e, st) {
      state = state.copyWith(
        isLoading: false,
        error: have == null ? e.toString() : null,
        productList: have == null ? AsyncValue.error(e, st) : AsyncValue.data(have),
      );
    }
  }
                  
  /// Delete a Product Subtype
  Future<void> deleteProductSubType(List<int> subItemId) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      await usecase.deleteProductSubType(subItemId);
      state = state.copyWith(isLoading: false);
    } catch (e, st) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
        addUpdateResponse: AsyncValue.error(e, st),
      );
      rethrow;
    }
  }
  
  /// Get Product Report
  Future<void> getProductReport(String companyId) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final report = await usecase.getProductReport(companyId);
      state = state.copyWith(
        isLoading: false,
        productReport: AsyncValue.data(report),
      );
    } catch (e, st) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
        productReport: AsyncValue.error(e, st),
      );
    }
  }



}



