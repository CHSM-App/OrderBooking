import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/domain/usecase/checkin_usecase.dart';
import 'package:order_booking_app/domain/usecase/login_usecase.dart';
import 'package:order_booking_app/domain/usecase/auth_usecase.dart';
import 'package:order_booking_app/domain/usecase/employeelogin_usecase.dart';
import 'package:order_booking_app/domain/usecase/order_usecase.dart';

import 'package:order_booking_app/domain/usecase/product_usecase.dart';
import 'package:order_booking_app/domain/usecase/region.dart';

import 'package:order_booking_app/domain/usecase/shop_usecase.dart';
import 'package:order_booking_app/domain/usecase/invoice_usecase.dart';
import 'package:order_booking_app/domain/usecase/price_list_usecase.dart';
import 'package:order_booking_app/domain/usecase/settings_usecase.dart';
import 'package:order_booking_app/domain/usecase/shop_visit.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';

final authUsecaseProvider = Provider<AuthUsecase>((ref) {
  final authRepo = ref.watch(authRepositoryProvider);
  return AuthUsecase(authRepo);
});

final employeeloginUsecaseProvider=Provider<EmployeeloginUsecase>((ref){
  final employeeloginRepo=ref.watch(employeeloginRepositoryProvider);
  return EmployeeloginUsecase(employeeloginRepo);
});

final adminloginUsecaseProvider=Provider<AdminloginUsecase>((ref){
  final adminloginRepo=ref.watch(adminloginRepositoryProvider);
  return AdminloginUsecase(adminloginRepo);
});


final addShopUsecaseProvider=Provider<ShopUsecase>((ref){
  final shopRepo=ref.watch(shopRepositoryProvider);
  return ShopUsecase(shopRepo);});

final checkInUsecaseProvider=Provider<CheckinUsecase>((ref){
  final checkInRepo=ref.watch(checkInRepositoryProvider);
  return CheckinUsecase(checkInRepo);});
  
final productUsecaseProvider=Provider<ProductUsecase>((ref){
  final productRepo=ref.watch(productRepositoryProvider);
  return ProductUsecase(productRepo);});

final visitUseCaseProvider = Provider<VisitUseCase>((ref) {
  final visitRepo = ref.watch(visitRepositoryProvider);
  return VisitUseCase(visitRepo);
});
final regionUseCaseofflineProvider = Provider<RegionUsecaseoffline>((ref) {
  final regionRepooffline = ref.watch(regionRepositorofflineProvider);
  return RegionUsecaseoffline(regionRepooffline);
});

final ordersUsecaseProvider=Provider<OrderUsecase>((ref){
  final ordersRepo=ref.watch(ordersRepositoryProvider);
  return OrderUsecase(ordersRepo);});

final settingsUsecaseProvider = Provider<SettingsUsecase>((ref) {
  return SettingsUsecase(ref.watch(settingsRepositoryProvider));
});

final priceListUsecaseProvider = Provider<PriceListUsecase>((ref) {
  return PriceListUsecase(ref.watch(priceListRepositoryProvider));
});

final invoiceUsecaseProvider = Provider<InvoiceUsecase>((ref) {
  return InvoiceUsecase(ref.watch(invoiceRepositoryProvider));
});
