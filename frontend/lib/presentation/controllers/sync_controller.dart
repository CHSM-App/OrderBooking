import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/presentation/providers/connectivity_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';

final syncControllerProvider = Provider<void>((ref) {
  // Listen to connectivity changes
  ref.listen<AsyncValue<List<ConnectivityResult>>>(
    connectivityProvider,
    (previous, next) async {
      // The first event (no previous) is the app starting, not coming back
      // online: the screens load their own data then.
      final wasOffline = previous?.value?.contains(ConnectivityResult.none) ?? false;
      final isOnline = next.value != null && !next.value!.contains(ConnectivityResult.none);
      
          final companyId = ref.read(adminloginViewModelProvider).companyId??"";
          final userId = ref.read(adminloginViewModelProvider).userId;
          final regionId = ref.read(adminloginViewModelProvider).regionId?? 0;
          final type = (ref.read(tokenProvider).roleId ?? 0) == 3 ? 2 : 1;
      // Trigger sync only when transitioning from offline -> online
      if (wasOffline && isOnline && companyId.isNotEmpty ) {
        try {
          // Call sync methods for all offline data
          await ref.read(visitViewModelProvider.notifier).sync();
          // Van sales before anything that may pay them (receipts, Phase 4).
          await ref.read(invoiceProvider.notifier).syncVanSales();
          await ref.read(shopViewModelProvider.notifier).getEmpShopList(companyId, regionId,type);
          await ref.read(productViewModelProvider.notifier).fetchProductList(companyId);
          await ref.read(ordersViewModelProvider.notifier).getAllOrders(userId);
         // await ref.read(regionofflineViewModelProvider.notifier).fetchRegions(companyId);

        } catch (e) {

        }
      }
    },
  );
});
