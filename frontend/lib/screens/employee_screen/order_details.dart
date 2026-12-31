





import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/once.dart';
import 'package:order_booking_app/presentation/controllers/sync_controller.dart';
import 'package:order_booking_app/widgets/delivery_date.dart';
import 'package:order_booking_app/screens/admin_screen/create_invoice_sheet.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/screens/employee_screen/order_printPdf.dart';
import 'package:order_booking_app/screens/admin_screen/distribution_screens.dart';
import 'package:order_booking_app/screens/payment_sheet.dart';


class OrderDetailsPage extends ConsumerStatefulWidget {
  final Order order;
  final int orderNumber;

  const OrderDetailsPage({
    Key? key,
    required this.order,
    required this.orderNumber,
  }) : super(key: key);

  @override
  ConsumerState<OrderDetailsPage> createState() => _OrderDetailsPageState();
}

class _OrderDetailsPageState extends ConsumerState<OrderDetailsPage> with TickerProviderStateMixin {
  late AnimationController _headerController;
  late AnimationController _itemsController;
  late AnimationController _summaryController;
  
  late Animation<double> _headerAnimation;
  late Animation<double> _summaryAnimation;
  
  List<AnimationController> _itemControllers = [];
  List<Animation<double>> _itemAnimations = [];

  @override
  void initState() {
    super.initState();
    
    // Header animation
    _headerController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _headerAnimation = CurvedAnimation(
      parent: _headerController,
      curve: Curves.easeOutCubic,
    );
    
    // Items animation controller
    _itemsController = AnimationController(
      duration: const Duration(milliseconds: 100),
      vsync: this,
    );
    
    // Summary animation
    _summaryController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _summaryAnimation = CurvedAnimation(
      parent: _summaryController,
      curve: Curves.easeOutCubic,
    );
    
    // Create animation controllers for each item with staggered delay
    for (int i = 0; i < widget.order.items.length; i++) {
      final controller = AnimationController(
        duration: const Duration(milliseconds: 500),
        vsync: this,
      );
      final animation = CurvedAnimation(
        parent: controller,
        curve: Curves.easeOutCubic,
      );
      _itemControllers.add(controller);
      _itemAnimations.add(animation);
    }
    
    // Start animations
    _startAnimations();
  }

  // All together: a 100 ms stagger per line hid a 30-line order's totals for
  // ~3 s, and its awaits called forward() on disposed controllers after a
  // quick back.
  void _startAnimations() {
    _headerController.forward();
    for (final c in _itemControllers) {
      c.forward();
    }
    _summaryController.forward();
  }

  @override
  void dispose() {
    _headerController.dispose();
    _itemsController.dispose();
    _summaryController.dispose();
    for (var controller in _itemControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  String _formatDate(String isoDate) {
    try {
      final date = DateTime.parse(isoDate);
      final months = [
        'January', 'February', 'March', 'April', 'May', 'June',
        'July', 'August', 'September', 'October', 'November', 'December'
      ];
      
      return '${months[date.month - 1]} ${date.day}, ${date.year}';
    } catch (e) {
      return isoDate;
    }
  }

  String _formatTime(String isoDate) {
    try {
      final date = DateTime.parse(isoDate);
      final hour = date.hour > 12 ? date.hour - 12 : (date.hour == 0 ? 12 : date.hour);
      final minute = date.minute.toString().padLeft(2, '0');
      final period = date.hour >= 12 ? 'PM' : 'AM';
      return '$hour:$minute $period';
    } catch (e) {
      return '';
    }
  }

  // A synced order not yet delivered or invoiced. An order cached before
  // status existed has none; it counts as booked unless delivered.
  bool get _canCancel {
    final o = widget.order;
    if (o.serverOrderId == null) return false;
    final status = o.status ?? (o.isDelivered == 1 ? 'delivered' : 'booked');
    return status == 'booked' || status == 'pending_approval';
  }

  // Order approval (Phase 9): the admin, not in Field work.
  bool get _canDecide {
    final t = ref.read(tokenProvider);
    return widget.order.status == 'pending_approval' && t.roleId == 1 && !t.fieldMode;
  }

  // Office invoicing: the admin (not in Field work) invoices a booked order.
  bool get _canInvoice {
    final t = ref.read(tokenProvider);
    return _canCancel && widget.order.status != 'pending_approval' && widget.order.invoiceId == null && t.roleId == 1 && !t.fieldMode &&
        ref.read(settingsProvider).invoicingEnabled;
  }

  // Open: not cancelled, delivered or invoiced (a queued one too).
  bool get _open {
    final o = widget.order;
    return !o.isCancelled && o.isDelivered != 1 && o.invoiceId == null;
  }

  /// A future order's delivery day: the admin any order, the SO their own.
  /// Queued orders change on the phone; synced ones online.
  Future<void> _changeDeliveryDate() async {
    final picked = await pickDeliveryDate(context, widget.order.deliveryDate);
    if (picked == null || !mounted) return;
    try {
      await ref.read(ordersViewModelProvider.notifier).setDeliveryDate(widget.order, picked);
      final t = ref.read(tokenProvider);
      await rescheduleDeliveryReminders(ref.read, admin: t.roleId == 1 && !t.fieldMode);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('To deliver ${deliveryDateLabel(picked)}'), backgroundColor: Colors.green));
      Navigator.pop(context, true); // the list refreshes
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _cancel() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: TextField(
          controller: reason,
          maxLength: 200,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep order')),
          TextButton(
            onPressed: () => reason.text.trim().isEmpty ? null : Navigator.pop(c, true),
            child: const Text('Cancel order', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    // No dispose(): the dialog still rebuilds its field while animating out.
    final text = reason.text.trim();
    if (ok != true || text.isEmpty) return;
    try {
      await ref.read(ordersViewModelProvider.notifier).cancelOrder(widget.order.serverOrderId!, text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Order cancelled'), backgroundColor: Colors.green));
      Navigator.pop(context, true); // the list refreshes
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: const Text('Order Details'),

        elevation: 0,
        actions: [
          if (_canDecide) ...[
            IconButton(
              tooltip: 'Approve',
              icon: const Icon(Icons.check_circle_outline),
              onPressed: () async {
                if (await decideOrder(context, ref, widget.order.serverOrderId!, approve: true) && context.mounted) Navigator.pop(context);
              },
            ),
            IconButton(
              tooltip: 'Reject',
              icon: const Icon(Icons.block),
              onPressed: () async {
                if (await decideOrder(context, ref, widget.order.serverOrderId!, approve: false) && context.mounted) Navigator.pop(context);
              },
            ),
          ],
          if (_canInvoice)
            IconButton(
              tooltip: 'Create invoice',
              icon: const Icon(Icons.receipt_long_outlined),
              onPressed: () => showCreateInvoiceSheet(context, widget.order),
            ),
          if (widget.order.invoiceId != null)
            IconButton(
              tooltip: 'View invoice',
              icon: const Icon(Icons.receipt_long),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => InvoiceDetailScreen(invoiceId: widget.order.invoiceId!)),
              ),
            ),
          // One tap, with any payment still due (SO, ASM or admin).
          if (widget.order.isDelivered != 1 && !widget.order.isCancelled)
            IconButton(
              tooltip: 'Deliver',
              icon: const Icon(Icons.local_shipping_outlined),
              onPressed: () async {
                if (await deliverWithPayment(context, ref, widget.order) && context.mounted) Navigator.pop(context, true);
              },
            ),
          if (_canCancel)
            IconButton(
              tooltip: 'Cancel order',
              icon: const Icon(Icons.cancel_outlined),
              onPressed: () => once(_cancel),
            ),
          IconButton(
            icon: const Icon(Icons.print),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OrderPrintPreviewPage(
                    order: widget.order,
                    orderNumber: widget.orderNumber,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Order Header Card with animation
            FadeTransition(
              opacity: _headerAnimation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, -0.3),
                  end: Offset.zero,
                ).animate(_headerAnimation),
                child: _buildOrderHeader(context),
              ),
            ),
            
            // Order Items List with staggered animation
            _buildOrderItems(context),
            
            // Price Summary with animation
            FadeTransition(
              opacity: _summaryAnimation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.3),
                  end: Offset.zero,
                ).animate(_summaryAnimation),
                child: _buildPriceSummary(context),
              ),
            ),
            
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16), // Reduced from 20
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10), // Reduced from 12
                decoration: BoxDecoration(
                  color: Colors.green[50],
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.receipt_long,
                  color: Colors.green,
                  size: 24, // Reduced from 28
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Order#${widget.orderNumber}',
                      style: const TextStyle(
                        fontSize: 18, // Reduced from 20
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatDate(widget.order.orderDate),
                      style: TextStyle(
                        fontSize: 13, // Reduced from 14
                        color: Colors.grey[600],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12), // Reduced from 20
          const Divider(),
          const SizedBox(height: 10), // Reduced from 16
          
          // Order Information
          _buildInfoRow(Icons.access_time, 'Time', _formatTime(widget.order.orderDate)),
          const SizedBox(height: 8), // Reduced from 12
          _buildInfoRow(Icons.person_outline, 'Employee Name', widget.order.empName ?? 'Not found'),
          const SizedBox(height: 8),
          _buildInfoRow(Icons.store_outlined, 'Shop', widget.order.shopNamep ?? 'Unknown Shop'),
          const SizedBox(height: 8),
          _buildInfoRow(Icons.location_on_outlined, 'Address', widget.order.address ?? 'Unknown'),
          const SizedBox(height: 8),
          _buildInfoRow(Icons.shopping_bag_outlined, 'Total Items', widget.order.items.length.toString()),
          if (widget.order.deliveryDate != null || _open) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: _open ? () => once(_changeDeliveryDate) : null,
              child: Row(children: [
                Expanded(
                  child: _buildInfoRow(Icons.event_outlined, 'Deliver on',
                      widget.order.deliveryDate == null ? 'Not set' : deliveryDateLabel(widget.order.deliveryDate!)),
                ),
                if (_open) Icon(Icons.edit_calendar_outlined, size: 18, color: Colors.grey[600]),
              ]),
            ),
          ],
          if (widget.order.status != null) ...[
            const SizedBox(height: 8),
            _buildInfoRow(Icons.flag_outlined, 'Status', _statusLabel(widget.order.status!)),
          ],
          if (widget.order.source == 'phone') ...[
            const SizedBox(height: 8),
            _buildInfoRow(Icons.phone_in_talk_outlined, 'Taken', 'By call'),
          ],
          if ((widget.order.paidAmount ?? 0) > 0) ...[
            const SizedBox(height: 8),
            _buildInfoRow(
              Icons.payments_outlined,
              'Paid',
              widget.order.paidAmount! >= widget.order.payable
                  ? '₹${widget.order.paidAmount!.toStringAsFixed(2)} (in full)'
                  : '₹${widget.order.paidAmount!.toStringAsFixed(2)} · due ₹${(widget.order.payable - widget.order.paidAmount!).toStringAsFixed(2)}',
            ),
          ],
          if (widget.order.cancelReason != null) ...[
            const SizedBox(height: 8),
            _buildInfoRow(Icons.block_outlined, 'Cancelled because', widget.order.cancelReason!),
          ],
          if (widget.order.notes != null) ...[
            const SizedBox(height: 8),
            _buildInfoRow(Icons.notes_outlined, 'Notes', widget.order.notes!),
          ],
        ],
      ),
    );
  }

  static String _statusLabel(String s) => switch (s) {
        'pending_approval' => 'Waiting for approval',
        'booked' => 'Booked',
        'invoiced' => 'Invoiced',
        'delivered' => 'Delivered',
        'cancelled' => 'Cancelled',
        _ => s,
      };

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Colors.grey[600]), // Reduced from 20
        const SizedBox(width: 10), // Reduced from 12
        SizedBox(
          width: 110,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13, // Reduced from 14
              color: Colors.grey[600],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 13, // Reduced from 14
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildOrderItems(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16), // Reduced from 20
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Order Items',
                style: TextStyle(
                  fontSize: 16, // Reduced from 18
                  fontWeight: FontWeight.bold,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8, // Reduced from 10
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.blue[50],
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${widget.order.items.length} items',
                  style: TextStyle(
                    fontSize: 11, // Reduced from 12
                    fontWeight: FontWeight.w600,
                    color: Colors.blue[700],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16), // Reduced from 20
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: widget.order.items.length,
            separatorBuilder: (context, index) => const Divider(height: 20), // Reduced from 24
            itemBuilder: (context, index) {
              final item = widget.order.items[index];
              return FadeTransition(
                opacity: _itemAnimations[index],
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.3, 0),
                    end: Offset.zero,
                  ).animate(_itemAnimations[index]),
                  child: _buildOrderItemCard(item, index + 1),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOrderItemCard(OrderItem item, int itemNumber) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Item number badge
        Container(
          width: 28, // Reduced from 32
          height: 28, // Reduced from 32
          decoration: BoxDecoration(
            color: Colors.green[50],
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              '$itemNumber',
              style: TextStyle(
                fontSize: 13, // Reduced from 14
                fontWeight: FontWeight.bold,
                color: Colors.green[700],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12), // Reduced from 16
        
        // Item details
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${item.productName ?? item.productId}',
                      style: const TextStyle(
                        fontSize: 14, // Reduced from 15
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${(item.totalPrice).toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 15, // Reduced from 16
                      fontWeight: FontWeight.bold,
                      color: Colors.green,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8), // Reduced from 12
              
              // Quantity and price details
              Container(
                padding: const EdgeInsets.all(10), // Reduced from 12
                decoration: BoxDecoration(
                  color: Colors.grey[50],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    // Row(
                    //   mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    //   children: [
                    //     Row(
                    //       children: [
                    //         Icon(Icons.inventory_2_outlined, 
                    //           size: 15, // Reduced from 16
                    //           color: Colors.grey[700]
                    //         ),
                    //         const SizedBox(width: 6), // Reduced from 8
                    //         Text(
                    //           'Unit',
                    //           style: TextStyle(
                    //             fontSize: 12, // Reduced from 13
                    //             color: Colors.grey[700],
                    //           ),
                    //         ),
                    //       ],
                    //     ),
                    //     Text(
                    //       '${item.productUnit} ${item.measuringUnit ?? ''}'.trim(),
                    //       style: const TextStyle(
                    //         fontSize: 12, // Reduced from 13
                    //         fontWeight: FontWeight.w600,
                    //       ),
                    //     ),
                    //   ],
                    // ),
                    // const SizedBox(height: 6), // Reduced from 8
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.shopping_cart_outlined, 
                              size: 15,
                              color: Colors.grey[700]
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Quantity',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[700],
                              ),
                            ),
                          ],
                        ),
                        Text(
                          item.quantityLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.currency_rupee, 
                              size: 15,
                              color: Colors.grey[700]
                            ),
                            const SizedBox(width: 6),
                            Text(
                              (item.qtyPerBox ?? 0) > 0 ? 'Price per box' : 'Price per unit',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[700],
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '₹${(item.price).toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    if ((item.discountTotal ?? 0) > 0)
                      _smallRow('Discount', '− ₹${item.discountTotal!.toStringAsFixed(2)}'),
                    if ((item.taxAmount ?? 0) > 0)
                      _smallRow('GST ${item.taxRate?.toStringAsFixed(item.taxRate! % 1 == 0 ? 0 : 2) ?? ''}%',
                          '₹${item.taxAmount!.toStringAsFixed(2)}'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _smallRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
            Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ),
      );

  /// The invoice's total less the order's, to the paisa (0 when not invoiced).
  double get _invoiceDiff =>
      ((widget.order.payable - widget.order.totalPrice) * 100).roundToDouble() / 100;

  Widget _summaryRow(String label, double value, {String sign = ''}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, color: Colors.white)),
            Text('$sign₹${value.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w600)),
          ],
        ),
      );

  Widget _buildPriceSummary(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(16), // Reduced from 20
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.green[400]!, Colors.green[600]!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.green.withOpacity(0.3),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Subtotal',
                
                style: TextStyle(
                  fontSize: 13, // Reduced from 14
                  color: Colors.white,
                ),
              ),
              Text(
                '₹${(widget.order.subtotal ?? widget.order.totalPrice).toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 13,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if ((widget.order.discountTotal ?? 0) > 0) _summaryRow('Discount', widget.order.discountTotal!, sign: '− '),
          if ((widget.order.taxAmount ?? 0) > 0) _summaryRow('GST', widget.order.taxAmount!),
          // As on its invoice: the round-off (or, short supply, what the invoice left out).
          if (_invoiceDiff != 0)
            _summaryRow(_invoiceDiff.abs() < 1 ? 'Round off' : 'Invoice change', _invoiceDiff.abs(),
                sign: _invoiceDiff < 0 ? '− ' : '+ '),
          const SizedBox(height: 10), // Reduced from 12
          const Divider(color: Colors.white, height: 1),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Amount',
                style: TextStyle(
                  fontSize: 16, // Reduced from 18
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              Text(
                '₹${widget.order.payable.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 22, // Reduced from 24
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
