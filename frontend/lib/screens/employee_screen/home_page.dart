import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/presentation/viewModels/orders_viewmodel.dart';
import 'package:order_booking_app/presentation/viewModels/shop_visit.dart';
import 'package:order_booking_app/screens/employee_screen/add_shop_screen.dart';
import 'package:order_booking_app/screens/employee_screen/attendence.dart';
import 'package:order_booking_app/screens/daily_expenses_screen.dart';
import 'package:order_booking_app/screens/employee_screen/expenses_screen.dart';
import 'package:order_booking_app/screens/shop_account.dart';
import 'package:order_booking_app/screens/admin_screen/distribution_screens.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/screens/admin_screen/stock_screens.dart';
import 'package:order_booking_app/screens/dispatch_screens.dart';
import 'package:order_booking_app/screens/field_mode.dart';
import 'package:order_booking_app/screens/quick_actions.dart';
import 'package:order_booking_app/screens/quotations_screen.dart';

class HomePage extends ConsumerStatefulWidget {
  /// Switches the bottom navigation's tab (1: shops, 2: orders).
  final ValueChanged<int>? onOpenTab;
  const HomePage({Key? key, this.onOpenTab}) : super(key: key);

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );

    _fadeAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );

    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: Curves.easeOutCubic,
          ),
        );

    _animationController.forward();

    Future.microtask(() {
      final userId    = ref.read(adminloginViewModelProvider).userId;

      // Orders (today's stat counts) and regions load in the Orders and Shops
      // tabs, which the navigation builds with this one: loading them here
      // too downloaded both twice, and the two order lists raced.
      ref.read(visitViewModelProvider.notifier).purgeOldSyncedVisits();
      ref
          .read(visitViewModelProvider.notifier)
          .getTodayVisitCount(userId);
    });
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  // Bumped on pull-to-refresh so "Collected today" reloads.
  int _refreshes = 0;

  Future<void> _onRefresh() async {
    setState(() => _refreshes++);
    try {
      final userId = ref.read(adminloginViewModelProvider).userId;

      // Refresh orders as well so counts stay current (the same list the
      // Orders tab shows: synced plus still queued on this phone).
      await ref
          .read(ordersViewModelProvider.notifier)
          .getAllOrders(userId);

      await ref
          .read(visitViewModelProvider.notifier)
          .fetchEmployeeVisits(userId);
    } catch (e) {
      debugPrint("Refresh error: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      body: RefreshIndicator(
        color: const Color(0xFF6C63FF),
        backgroundColor: Colors.white,
        displacement: 70,
        onRefresh: _onRefresh,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SlideTransition(
            position: _slideAnimation,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(20),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      _buildPerformanceSection(),
                      const SizedBox(height: 20),
                      _buildQuickActions(context),
                      const SizedBox(height: 24),
                      _buildStatsOverview(),
                      const SizedBox(height: 16),
                      CollectedTodayCard(key: ValueKey(_refreshes)),
                      // Today's beat and this month's target (Phase 9); hidden when none.
                      // Beats and targets can't be set up yet, so don't ask the server.
                      if (showUnfinishedFeatures) ...[
                        TodayBeatCard(key: ValueKey('beat$_refreshes')),
                        MyTargetCard(key: ValueKey('target$_refreshes')),
                      ],
                      const SizedBox(height: 44),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatsOverview() {
    final ordersState orders = ref.watch(ordersViewModelProvider);
    final EmployeeVisitState visits = ref.watch(visitViewModelProvider);
    final roleId = ref.watch(tokenProvider).roleId ?? 0;
    final locationLabel = roleId == 3 ? 'Distributers' : 'Shops';

    final takenCount   = orders.todayOrdars     ?? 0;
    final takenTotal   = orders.takenTotalPrice  ?? 0.0;
    final delivCount   = orders.deliveredCount   ?? 0;
    final delivRevenue = orders.deliveredRevenue ?? 0.0;
    final shopsVisited = visits.visitedShops     ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Section header ────────────────────────────────────────────────
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            "Today's Overview",
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Color(0xFF2D3142),
              letterSpacing: 0.2,
            ),
          ),
        ),

        // ── Top summary card ──────────────────────────────────────────────
        _SummaryCard(
          label: 'Orders Taken',
          count: takenCount,
          totalLabel: 'Total Order Value',
          totalValue: '₹${takenTotal.toStringAsFixed(2)}',
          accentColor: const Color(0xFF6C63FF),
          icon: Icons.receipt_long_rounded,
        ),

        const SizedBox(height: 10),

        // ── Bottom row: 3 mini cards ──────────────────────────────────────
        Row(
          children: [
            Expanded(
              child: _MiniStatCard(
                label: 'Delivered',
                value: delivCount.toString(),
                sub: '₹${delivRevenue.toStringAsFixed(0)}',
                icon: Icons.check_circle_outline_rounded,
                color: const Color(0xFF00C853),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniStatCard(
                label: 'Del. Revenue',
                value: '₹${_compactAmount(delivRevenue)}',
                sub: '$delivCount orders',
                icon: Icons.payments_outlined,
                color: const Color(0xFFFFA726),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniStatCard(
                label: locationLabel,
                value: shopsVisited.toString(),
                sub: 'Visited',
                icon: Icons.store_outlined,
                color: const Color(0xFFFF6B6B),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _compactAmount(double v) {
    if (v >= 100000) return '${(v / 100000).toStringAsFixed(1)}L';
    if (v >= 1000)   return '${(v / 1000).toStringAsFixed(1)}K';
    return v.toStringAsFixed(0);
  }

  // The day's work, one tap away. Shop tasks start from the shop list (a visit
  // is checked against the shop's location); the rest open straight.
  Widget _buildQuickActions(BuildContext context) {
    final roleId = ref.watch(tokenProvider).roleId ?? 0;
    final s = ref.watch(settingsProvider);
    final login = ref.read(adminloginViewModelProvider);
    final place = roleId == 3 ? 'distributor' : 'shop';
    void open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    void toShops(String task) {
      widget.onOpenTab?.call(1);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Pick the $place to $task.')));
    }

    return QuickActionsGrid(accent: const Color(0xFF7C6FDC), actions: [
      // The owner doing field work: back to the owner's screens.
      if (ref.watch(tokenProvider).fieldMode)
        QuickAction(Icons.admin_panel_settings_outlined, 'Back to owner', const Color(0xFF37474F),
            () => endFieldWork(context, ref)),
      QuickAction(Icons.add_shopping_cart_rounded, s.vanSalesEnabled ? 'Order or sell' : 'Take order',
          const Color(0xFF6C63FF), () => toShops(s.vanSalesEnabled ? 'take the order or sell' : 'take the order')),
      QuickAction(Icons.payments_outlined, 'Collect payment', const Color(0xFF00897B), () => toShops('collect the payment')),
      if (s.invoicingEnabled && s.vanSalesEnabled)
        QuickAction(Icons.assignment_return_outlined, 'Return goods', const Color(0xFFE64A19), () => toShops('take the goods back')),
      if (s.vanSalesEnabled)
        QuickAction(Icons.airport_shuttle_outlined, 'My van stock', const Color(0xFFF57C00),
            () => open(VanBookScreen(empId: login.userId, title: 'My van stock', canEdit: true))),
      if (roleId == 2 || roleId == 3)
        QuickAction(roleId == 3 ? Icons.warehouse_rounded : Icons.add_business_rounded,
            roleId == 3 ? 'Add distributor' : 'Add shop', const Color(0xFF00C853),
            () => open(AddShopScreen(isGodown: roleId == 3))),
      QuickAction(Icons.shopping_bag_outlined, 'My orders', const Color(0xFF5E35B1), () => widget.onOpenTab?.call(2)),
      if (s.invoicingEnabled)
        QuickAction(Icons.receipt_long_outlined, 'Invoices', const Color(0xFF1E88E5), () => open(const InvoicesScreen())),
      QuickAction(Icons.calendar_month_rounded, 'Attendance', const Color(0xFF8E24AA),
          () => open(AttendanceCalendarPage(empId: login.userId, joiningDate: login.joiningDate))),
      QuickAction(Icons.currency_rupee_rounded, 'Daily expenses', const Color(0xFF546E7A), () => open(const DailyExpensesScreen())),
      if (showUnfinishedFeatures && s.invoicingEnabled)
        QuickAction(Icons.local_shipping_outlined, 'My deliveries', const Color(0xFF6D4C41), () => open(const DispatchesScreen())),
      if (showUnfinishedFeatures)
        QuickAction(Icons.request_quote_outlined, 'Quotations', const Color(0xFF00ACC1), () => open(const QuotationsScreen())),
      if (showUnfinishedFeatures)
        QuickAction(Icons.receipt_outlined, 'My expenses', const Color(0xFF546E7A), () => open(const MyExpensesScreen())),
    ]);
  }

  Widget _buildPerformanceSection() {
    final employeeState = ref.watch(employeeloginViewModelProvider);
    final companyName =
        (employeeState.employeeDetails.value?.isNotEmpty ?? false)
            ? (employeeState.employeeDetails.value!.first.companyName ?? '')
            : '';

    final userName = ref.read(adminloginViewModelProvider).name ?? '';
    final roleId   = ref.read(adminloginViewModelProvider).roleId ?? 0;

    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good Morning'
        : hour < 17
            ? 'Good Afternoon'
            : 'Good Evening';

    String roleName;
    if (roleId.toString() == "2") {
      roleName = "Sales Officer";
    } else if (roleId.toString() == "3") {
      roleName = "ASM";
    } else {
      roleName = "User";
    }

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.fromARGB(255, 247, 107, 97),
            Color.fromARGB(255, 248, 45, 45),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color.fromARGB(255, 208, 71, 47).withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.waving_hand_rounded,
              color: Colors.white,
              size: 32,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$greeting, $roleName',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  userName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.3,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.business_rounded,
                      color: Colors.white70,
                      size: 13,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        companyName,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Summary Card ──────────────────────────────────────────────────────────────
class _SummaryCard extends StatelessWidget {
  final String label;
  final int count;
  final String totalLabel;
  final String totalValue;
  final Color accentColor;
  final IconData icon;

  const _SummaryCard({
    required this.label,
    required this.count,
    required this.totalLabel,
    required this.totalValue,
    required this.accentColor,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: accentColor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: accentColor, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count.toString(),
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1A1A1A),
                    height: 1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF9E9E9E),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 1,
            height: 40,
            color: const Color(0xFFEEEEEE),
            margin: const EdgeInsets.symmetric(horizontal: 16),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                totalValue,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: accentColor,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                totalLabel,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF9E9E9E),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Mini Stat Card ────────────────────────────────────────────────────────────
class _MiniStatCard extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;

  const _MiniStatCard({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const Spacer(),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: Color(0xFF1A1A1A),
              height: 1,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              color: Color(0xFF9E9E9E),
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: TextStyle(
              fontSize: 10,
              color: color.withOpacity(0.8),
              fontWeight: FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}