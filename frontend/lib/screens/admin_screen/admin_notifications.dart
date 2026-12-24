import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/stock_screens.dart';
import 'package:order_booking_app/screens/platform.dart';

/// The admin's inbox (Phase 7) and alerts (FEATURE_PLAN Phase 5): stock at or under its
/// threshold (negative stock from offline van sales first) and batches that
/// expire within 30 days. Read live from the server; nothing is stored.
class AdminNotificationPage extends ConsumerStatefulWidget {
  const AdminNotificationPage({super.key});

  @override
  ConsumerState<AdminNotificationPage> createState() => _AdminNotificationPageState();
}

class _AdminNotificationPageState extends ConsumerState<AdminNotificationPage>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;

  List<NotificationItem> notifications = [];
  bool _loading = true;
  String? _error;

  Future<void> _load() async {
    final repo = ref.read(stockRepositoryProvider);
    final batches = ref.read(settingsProvider).batchTrackingEnabled;
    try {
      final low = await repo.low();
      final expiring = batches ? await repo.batches(days: 30) : const [];
      final today = DateTime.now().toIso8601String().substring(0, 10);
      if (!mounted) return;
      setState(() {
        notifications = [
          for (final u in low)
            NotificationItem(
              icon: Icons.warning_rounded,
              iconColor: (u.stockQty ?? 0) < 0 ? Colors.red : Colors.orange,
              title: (u.stockQty ?? 0) < 0 ? 'Stock below zero' : 'Low stock',
              description: '${u.label}: ${piecesLabel(u.stockQty ?? 0, u.qtyPerBox)} left'
                  '${(u.stockQty ?? 0) < 0 ? ' (sold offline more than was in stock)' : ''}',
              time: '',
              isUnread: true,
            ),
          for (final b in expiring)
            NotificationItem(
              icon: Icons.event_busy_rounded,
              iconColor: (b.expiryDate ?? '').compareTo(today) < 0 ? Colors.red : Colors.deepOrange,
              title: (b.expiryDate ?? '').compareTo(today) < 0 ? 'Expired batch' : 'Batch expiring',
              description: '${b.productName ?? ''} · ${b.batchNo}: ${piecesLabel(b.qtyRemaining, b.qtyPerBox)}',
              time: b.expiryDate ?? '',
              isUnread: true,
            ),
        ];
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    )..forward();
    Future.microtask(() { if (ref.read(settingsProvider).inventoryEnabled) _load(); });
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  Widget _stockAlerts() {
    return _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(_error!, textAlign: TextAlign.center)))
          : notifications.isEmpty
          ? const Center(
              child: Text(
                "No stock alerts",
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.grey,
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: notifications.length,
              itemBuilder: (context, index) {
                return _AnimatedNotificationCard(
                  notification: notifications[index],
                  delay: index * 100,
                  onTap: () {
                    setState(() {
                      notifications[index].isUnread = false;
                    });
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const StockScreen()));
                    setState(() {
                    });
                  },
                );
              },
            );
  }

  @override
  Widget build(BuildContext context) {
    final stockOn = ref.watch(settingsProvider).inventoryEnabled;
    final appBar = AppBar(
      title: const Text('Notifications', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 20, color: Colors.white)),
      backgroundColor: const Color(0xFFFF6F00),
      iconTheme: const IconThemeData(color: Colors.white),
      centerTitle: false,
      titleSpacing: 0,
      elevation: 0,
      bottom: stockOn
          ? const TabBar(
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              indicatorColor: Colors.white,
              tabs: [Tab(text: 'Inbox'), Tab(text: 'Stock alerts')],
            )
          : null,
    );
    // Inbox: orders, deliveries, payments and the daily digests (Phase 7).
    if (!stockOn) return Scaffold(backgroundColor: Colors.grey[50], appBar: appBar, body: const InboxList());
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.grey[50],
        appBar: appBar,
        body: TabBarView(children: [const InboxList(), _stockAlerts()]),
      ),
    );
  }
}

// 🔹 NOTIFICATION DATA MODEL
class NotificationItem {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final String time;
  bool isUnread;

  NotificationItem({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.time,
    this.isUnread = false,
  });
}

// 🔹 ANIMATED NOTIFICATION CARD
class _AnimatedNotificationCard extends StatefulWidget {
  final NotificationItem notification;
  final int delay;
  final VoidCallback onTap;

  const _AnimatedNotificationCard({
    required this.notification,
    required this.delay,
    required this.onTap,
  });

  @override
  State<_AnimatedNotificationCard> createState() =>
      _AnimatedNotificationCardState();
}

class _AnimatedNotificationCardState extends State<_AnimatedNotificationCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0.3, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));

    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );

    Future.delayed(Duration(milliseconds: widget.delay), () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notification;

    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: n.isUnread ? Colors.blue[50] : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: n.isUnread
                ? Border.all(
                    color: const Color(0xFF2196F3).withOpacity(0.3),
                    width: 1.5,
                  )
                : null,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.06),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: n.iconColor.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(n.icon, color: n.iconColor),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                n.title,
                                style: TextStyle(
                                  fontWeight: n.isUnread
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            if (n.isUnread)
                              const CircleAvatar(
                                radius: 4,
                                backgroundColor: Color(0xFF2196F3),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          n.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.access_time_rounded,
                              size: 14,
                              color: Colors.grey[400],
                            ),
                            const SizedBox(width: 4),
                            Text(
                              n.time,
                              style: TextStyle(
                                color: Colors.grey[500],
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
