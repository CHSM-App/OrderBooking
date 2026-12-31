import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/presentation/controllers/sync_controller.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/admin_notifications.dart';
import 'package:order_booking_app/screens/admin_screen/admin_catalog_page.dart';
import 'package:order_booking_app/screens/admin_screen/admin_home_screen.dart';
import 'package:order_booking_app/screens/admin_screen/admin_orderList.dart';
import 'package:order_booking_app/screens/admin_screen/admin_profilescreen.dart';
import 'package:order_booking_app/screens/admin_screen/employeelist_screen.dart';
import 'package:order_booking_app/screens/platform.dart';

// ============================================
// SINGLE UNIFIED ADMIN DASHBOARD
// ============================================

class AdminDashboardScreen extends ConsumerStatefulWidget {
  const AdminDashboardScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<AdminDashboardScreen> createState() =>
      _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends ConsumerState<AdminDashboardScreen> {
  // Tabs as opened, Home first: back walks them back to Home, and opening Home
  // starts over, so back on Home always leaves the app.
  final List<int> _tabs = [0];
  int get _selectedIndex => _tabs.last;
  int _ordersFilterRequestId = 0;
  OrdersFilterType? _ordersInitialFilter;
  int? _ordersInitialOrderType;

  // Nav items with icons + labels
  final List<_NavItem> _navItems = const [
    _NavItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: 'Home'),
    _NavItem(icon: Icons.inventory_2_outlined, activeIcon: Icons.inventory_2_rounded, label: 'Products'),
    _NavItem(icon: Icons.shopping_cart_outlined, activeIcon: Icons.shopping_cart_rounded, label: 'Orders'),
    _NavItem(icon: Icons.people_outline_rounded, activeIcon: Icons.people_rounded, label: 'Employees'),
    _NavItem(icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: 'Profile'),
  ];

  StreamSubscription<Map<String, dynamic>>? _live;

  @override
  void initState() {
    super.initState();

    Future.microtask(() async {
      if (!mounted) return;
      ensureTermsAccepted(context, ref);
      refreshUnread(ref);
      _listen();
      final notifier = ref.read(adminloginViewModelProvider.notifier);
      // The profile is already loaded: every way in (splash, sign-in, field mode) loads it first.
      ref.read(settingsProvider.notifier).load(ref.read(adminloginViewModelProvider).companyId ?? '');

      // The company's 9 am "deliveries today" reminders on this phone.
      rescheduleDeliveryReminders(ref.read, admin: true);

      final mobileNo = ref.read(adminloginViewModelProvider).mobileNo;
      if (mobileNo != null && mobileNo.isNotEmpty) {
        await notifier.fetchAdminDetails(mobileNo);
      }
    });
    // Employees, orders and products: the IndexedStack below builds every tab
    // at once and each tab loads its own list; Home reads those.
  }

  // The live feed (Phase 7): a new order, delivery or payment refreshes the
  // badge and, for orders, the orders list, while this screen is open.
  Future<void> _listen() async {
    final dio = await ref.read(dioProvider.future);
    if (!mounted) return;
    _live = liveEvents(dio).listen((e) {
      if (!mounted) return;
      refreshUnread(ref);
      if ('${e['kind']}'.startsWith('order.')) {
        final companyId = ref.read(adminloginViewModelProvider).companyId ?? '';
        if (companyId.isNotEmpty) {
          ref.read(ordersViewModelProvider.notifier).getOrderList(companyId, useCacheFirst: false);
        }
      }
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  void navigateToTab(int index, {int ordersTab = 0}) {
    HapticFeedback.lightImpact();
    setState(() {
      if (index == 2 && ordersTab == 1) {
        _ordersInitialFilter = OrdersFilterType.today;
        _ordersInitialOrderType = 1;
        _ordersFilterRequestId++;
      } else if (index == 2 && ordersTab == 2) {
        _ordersInitialFilter = OrdersFilterType.today;
        _ordersInitialOrderType = 2;
        _ordersFilterRequestId++;
      }
      if (index == 0) {
        _tabs.clear();
      } else {
        _tabs.remove(index);
      }
      _tabs.add(index);
    });
  }

  @override
  Widget build(BuildContext context) {


    // final adminName = loginState.adminDetails?.maybeWhen(
    //   data: (list) => list.isNotEmpty ? list.first.adminName : '',
    //   orElse: () => '',
    // );
final adminName = ref.watch(
  adminloginViewModelProvider.select((s) => s.name),
);

    // Admin brand color
    const Color adminColor = Color(0xFFF57C00);

    // PopScope, not WillPopScope: Android 16's predictive back closes the app
    // without asking a WillPopScope on the first page.
    return PopScope(
      canPop: _tabs.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tabs.length > 1) setState(() => _tabs.removeLast());
      },
      child: Scaffold(
      // ================= APP BAR =================
      appBar: AppBar(
        backgroundColor: adminColor,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.white,
              child: Text(
                adminName != null && adminName.isNotEmpty
                    ? adminName[0].toUpperCase()
                    : "?",
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: adminColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Hi, $adminName",
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
        // The inbox, and stock alerts while stock is on.
        actions: [
          const UpiQrButton(),
          InboxBell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AdminNotificationPage()),
            ).then((_) => refreshUnread(ref)),
          ),
        ],
      ),

      // ================= BODY =================
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          AdminHomePage(onNavigate: navigateToTab),
          const AdminCatalogPage(),
          OrdersListPage(
            initialFilter: _ordersInitialFilter,
            initialOrderType: _ordersInitialOrderType,
            filterRequestId: _ordersFilterRequestId,
          ),
          const AdminEmployeesPage(),
          AdminProfilePage(
            mobileNo: ref.read(adminloginViewModelProvider).mobileNo ?? '',
          ),
        ],
      ),

      // ================= CUSTOM PILL BOTTOM NAV =================
      bottomNavigationBar: _PillBottomNavBar(
        currentIndex: _selectedIndex,
        items: _navItems,
        onTap: navigateToTab,
        activeColor: adminColor,
      ),
    ),
    );
  }
}

// ─────────────────────────────────────────────
// Data class for nav items
// ─────────────────────────────────────────────
class _NavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

// ─────────────────────────────────────────────
// Custom Pill Bottom Navigation Bar
// ─────────────────────────────────────────────
class _PillBottomNavBar extends StatelessWidget {
  final int currentIndex;
  final List<_NavItem> items;
  final ValueChanged<int> onTap;
  final Color activeColor;

  const _PillBottomNavBar({
    required this.currentIndex,
    required this.items,
    required this.onTap,
    required this.activeColor,
  });

  @override
  Widget build(BuildContext context) {
    final Color pillBg = activeColor.withOpacity(0.12);
    final Color inactiveColor = Colors.grey.shade500;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.07),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        top: 14,
        bottom: MediaQuery.of(context).padding.bottom + 14,
        left: 8,
        right: 8,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: List.generate(items.length, (index) {
          final item = items[index];
          final bool isActive = currentIndex == index;

          return GestureDetector(
            onTap: () => onTap(index),
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              padding: isActive
                  ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
                  : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isActive ? pillBg : Colors.transparent,
                borderRadius: BorderRadius.circular(50),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isActive ? item.activeIcon : item.icon,
                    size: 26,
                    color: isActive ? activeColor : inactiveColor,
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: isActive
                        ? Row(
                            children: [
                              const SizedBox(width: 6),
                              Text(
                                item.label,
                                style: TextStyle(
                                  color: activeColor,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}
