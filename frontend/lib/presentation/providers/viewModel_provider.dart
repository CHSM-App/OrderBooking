
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/network_service.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/repositories/auth_impl.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/presentation/providers/usecase_provider.dart';
import 'package:order_booking_app/presentation/viewModels/auth_model.dart';
import 'package:order_booking_app/presentation/viewModels/checkin_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/login_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/employee_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/network_model.dart';
import 'package:order_booking_app/presentation/viewModels/orders_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/product_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/region_viewmodel.dart';

import 'package:order_booking_app/presentation/viewModels/shop_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/invoice_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/price_list_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/settings_viewmodel.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/presentation/viewModels/shop_visit.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';

final networkServiceProvider = Provider((ref) => NetworkService());

final networkStateProvider =
    StateNotifierProvider<EnhancedNetworkStateNotifier, NetworkState>(
        (ref) => EnhancedNetworkStateNotifier());


final networkStatusProvider = StreamProvider<bool>((ref) {
  final service = ref.watch(networkServiceProvider);
  return service.onConnectivityChanged;
});

final authViewModelProvider =
    StateNotifierProvider<AuthViewModel, AsyncValue<void>>((ref) {
      final dio = ref.watch(dioProvider).value!;
      final authRepo = AuthImpl(ApiService(dio));
      return AuthViewModel(ref, authRepo);
    });


final employeeloginViewModelProvider =
    StateNotifierProvider<EmployeeloginViewModel, EmployeeloginState>((ref) {
  final usecase = ref.watch(employeeloginUsecaseProvider);
  return EmployeeloginViewModel(usecase);
});

final adminloginViewModelProvider =
    StateNotifierProvider<AdminloginViewModel, AdminloginState>((ref) {
  final usecase = ref.watch(adminloginUsecaseProvider);
  return AdminloginViewModel(usecase);
});


final shopViewModelProvider =
    StateNotifierProvider<ShopViewModel, ShopState>((ref) {
  final usecase = ref.watch(addShopUsecaseProvider);
  return ShopViewModel(usecase);
});

final checkInViewModelProvider =
    StateNotifierProvider<CheckinViewmodel, CheckinState>((ref) {
      final usecase = ref.watch(checkInUsecaseProvider);
  return CheckinViewmodel(usecase);
});

final productViewModelProvider =
    StateNotifierProvider<ProductViewModel, ProductState>((ref) {
  final usecase = ref.watch(productUsecaseProvider);
  return ProductViewModel(usecase);
});

final visitViewModelProvider =
    StateNotifierProvider<VisitViewModel, EmployeeVisitState>((ref) {
  final usecase = ref.watch(visitUseCaseProvider);
  return VisitViewModel(usecase);
});


final regionofflineViewModelProvider =
    StateNotifierProvider<RegionofflineViewModel, RegionState>((ref) {
  final usecase = ref.watch(regionUseCaseofflineProvider);
  return RegionofflineViewModel(usecase);
});

final ordersViewModelProvider =
    StateNotifierProvider<ordersStateNotifier, ordersState>((ref) {
  final usecase = ref.watch(ordersUsecaseProvider);
  final reports = ref.watch(reportsRepositoryProvider);
  return ordersStateNotifier(usecase, dashboard: reports.dashboard);
});



/// Company settings and switches; [CompanySettings.defaults] until loaded.
final settingsProvider = StateNotifierProvider<SettingsViewModel, CompanySettings>((ref) {
  return SettingsViewModel(ref.watch(settingsUsecaseProvider));
});

/// The company's price lists (device copy, then the server's).
final priceListProvider = StateNotifierProvider<PriceListViewModel, List<PriceList>>((ref) {
  return PriceListViewModel(ref.watch(priceListUsecaseProvider));
});

/// Invoices, and this phone's van sales (FEATURE_PLAN Phase 2).
final invoiceProvider = StateNotifierProvider<InvoiceViewModel, InvoiceState>((ref) {
  return InvoiceViewModel(ref.watch(invoiceUsecaseProvider));
});
