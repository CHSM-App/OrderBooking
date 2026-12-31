import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/presentation/providers/connectivity_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/services/delivery_reminders.dart';

/// Sends everything this phone has queued, then refreshes its copies. Each
/// step runs on its own (one failing never stops the rest). Shops go first:
/// visits and orders taken at a shop added offline wait for its server id.
/// Van sales go before the orders and payments that may refer to them.
/// One run at a time; a second call waits for the running one.
final syncAllProvider = Provider<Future<void> Function()>((ref) {
  Future<void>? running;
  Future<void> run() async {
    final login = ref.read(adminloginViewModelProvider);
    final companyId = login.companyId ?? '';
    if (companyId.isEmpty) return;
    final roleId = ref.read(tokenProvider).roleId ?? 0;
    final type = roleId == 3 ? 2 : 1;
    Future<void> step(String name, Future<void> Function() f) async {
      try {
        await f();
      } catch (e) {
        debugPrint('sync $name failed: $e');
      }
    }

    await step('shops', () => ref.read(shopViewModelProvider.notifier).getEmpShopList(companyId, login.regionId ?? 0, type));
    await step('visits', () => ref.read(visitViewModelProvider.notifier).sync());
    await step('van sales', () => ref.read(invoiceProvider.notifier).syncVanSales());
    await step('orders', () => ref.read(ordersViewModelProvider.notifier).getAllOrders(login.userId));
    await step('products', () => ref.read(productViewModelProvider.notifier).fetchProductList(companyId));
    await step('reminders', () => rescheduleDeliveryReminders(ref.read, admin: roleId == 1));
  }

  return () => running ??= run().whenComplete(() => running = null);
});

/// The 9 am reminders from the orders with a delivery day: pushed by the
/// server when it and this phone can (the phone's own are cancelled), else
/// set here: an SO's from the phone's own orders (offline too), the admin's
/// from the server. Never throws: offline the admin's stay as they were.
/// ponytail: the server's answer is kept in memory only; an app opened
/// offline sets its own until it reaches the server (a day may remind twice).
Future<void> rescheduleDeliveryReminders(T Function<T>(ProviderListenable<T>) read, {required bool admin}) async {
  try {
    final token = await DeliveryReminders.pushToken();
    if (token != null) {
      try {
        _serverPushes = (await read(apiServiceProvider).savePushToken({'token': token}) as Map)['push'] == true;
      } catch (e) {
        debugPrint('push token not saved: $e'); // offline: the last answer stands
      }
    }
    if (token != null && _serverPushes) return DeliveryReminders.reschedule(const {});
    final today = nowIst().toIso8601String().substring(0, 10);
    await DeliveryReminders.reschedule(await read(ordersViewModelProvider.notifier).deliveryDays(today, company: admin));
  } catch (e) {
    debugPrint('delivery reminders: $e');
  }
}

bool _serverPushes = false;

final syncControllerProvider = Provider<void>((ref) {
  // Listen to connectivity changes
  ref.listen<AsyncValue<List<ConnectivityResult>>>(
    connectivityProvider,
    (previous, next) async {
      // The first event (no previous) is the app starting, not coming back
      // online: the screens load their own data then.
      final wasOffline = previous?.value?.contains(ConnectivityResult.none) ?? false;
      final isOnline = next.value != null && !next.value!.contains(ConnectivityResult.none);
      // Sync only when going from offline to online.
      if (wasOffline && isOnline) await ref.read(syncAllProvider)();
    },
  );
});
