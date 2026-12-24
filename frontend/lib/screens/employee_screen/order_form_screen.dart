import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/core/schemes.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/models/visite.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/employee_screen/main_navigation_screen.dart';
import 'package:order_booking_app/screens/quotations_screen.dart';
import 'package:uuid/uuid.dart';

class _AppColors {
  static const orange = Color(0xFFFF8C42);
  static const white = Color(0xFFFFFFFF);
  static const textDark = Color(0xFF2D2D2D);
  static const textGray = Color(0xFF6B7280);
  static const iconGray = Color(0xFF9CA3AF);
  static const green = Color(0xFF10B981);
  static const red = Color(0xFFEF4444);
  static const border = Color(0xFFE5E7EB);
  static const orangeLight = Color(0xFFFFF4E6);
  static const bgLight = Color(0xFFF9FAFB);
}

/// One sellable choice: a product's unit (pack size), or the product itself
/// when it has no units (then the price is typed by hand).
class _ProductVariant {
  final Product product;
  final ProductSubType? unit;

  _ProductVariant(this.product, this.unit);

  String get displayLabel =>
      unit == null ? (product.productName ?? '') : '${product.productName ?? ''} · ${unit!.label}';

  /// The unit's box size, else the product's; null = sold by the piece.
  int? get quantityPerBox {
    final q = unit?.quantityPerBox ?? product.quantityPerBox;
    return q != null && q > 0 ? q : null;
  }

  String get uniqueKey => '${product.productId}_${unit?.subItemId ?? 0}';
}

/// A line being edited in step 2.
class _TempOrderItem {
  final _ProductVariant variant;
  /// The shop's price for the unit (price list, else unit price); null = none.
  final double? listPrice;
  final priceController = TextEditingController();
  final quantityController = TextEditingController();
  final looseController = TextEditingController();
  final discountController = TextEditingController();
  bool discountIsPct = true;

  _TempOrderItem(this.variant, this.listPrice) {
    if (listPrice != null) priceController.text = listPrice!.toStringAsFixed(2);
  }

  double get price => double.tryParse(priceController.text) ?? 0;
  int get quantity => int.tryParse(quantityController.text) ?? 0;
  int get looseQty => int.tryParse(looseController.text) ?? 0;
  double get discount => double.tryParse(discountController.text) ?? 0;

  /// For core/money.dart. [fixedPrice]: staff may not edit prices, so the
  /// list price and no discount (what the server will do anyway).
  MoneyLine toMoneyLine({required bool fixedPrice}) => MoneyLine(
        price: fixedPrice && listPrice != null ? listPrice! : price,
        quantity: quantity,
        looseQty: variant.quantityPerBox == null ? 0 : looseQty,
        qtyPerBox: variant.quantityPerBox,
        discountPct: fixedPrice || !discountIsPct ? 0 : discount,
        discountAmount: fixedPrice || discountIsPct ? 0 : discount,
        taxRate: variant.product.taxRate,
        inclusive: variant.product.priceInclusiveTax,
      );

  /// Null when the line can be ordered, else why not.
  String? problem({required bool fixedPrice}) {
    final p = fixedPrice && listPrice != null ? listPrice! : price;
    if (p <= 0) return 'Set a price for ${variant.displayLabel}';
    if (quantity == 0 && looseQty == 0) return 'Set a quantity for ${variant.displayLabel}';
    final qpb = variant.quantityPerBox;
    if (qpb != null && looseQty >= qpb) return 'Pieces must be fewer than a box ($qpb) for ${variant.displayLabel}';
    return null;
  }

  void dispose() {
    for (final c in [priceController, quantityController, looseController, discountController]) {
      c.dispose();
    }
  }
}

class OrderFormScreen extends ConsumerStatefulWidget {
  final ShopDetails shop;
  final VisitPayload visit;

  const OrderFormScreen({Key? key, required this.shop, required this.visit})
      : super(key: key);

  @override
  ConsumerState<OrderFormScreen> createState() => _OrderFormScreenState();
}

class _OrderFormScreenState extends ConsumerState<OrderFormScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  late VisitPayload _visit;

  // All selected order items (keyed by uniqueKey)
  final Map<String, _TempOrderItem> _orderItems = {};
  List<_ProductVariant> _allVariants = [];
  List<_ProductVariant> _filteredVariants = [];
  final Set<String> _selectedKeys = {};

  // Tab controller for two-step UI
  late TabController _tabController;
  bool _showProductList = true; // Step 1: select products, Step 2: set prices

  // Order-level discount (% or ₹) and notes.
  final _orderDiscountController = TextEditingController();
  bool _orderDiscountIsPct = true;
  final _notesController = TextEditingController();
  /// The shop's balance from the server; null offline or without a credit limit.
  double? _balance;

  @override
  void initState() {
    super.initState();
    _visit = widget.visit;
    _tabController = TabController(length: 2, vsync: this);
    Future.microtask(() {
      ref.read(productViewModelProvider.notifier).fetchProductList(
            ref.read(adminloginViewModelProvider).companyId ?? '',
          );
      // The shop's price list prices each unit (device copy works offline).
      ref.read(priceListProvider.notifier).load();
      // Trade schemes, so the form shows what the server will charge (Phase 9).
      ref.read(schemeBookProvider.notifier).load();
      // For the credit-limit warning (online only; it never blocks the order).
      final shopId = widget.shop.shopId ?? 0;
      if (widget.shop.creditLimit != null && shopId != 0) {
        ref.read(invoiceProvider.notifier).statement(shopId).then(
              (s) => mounted ? setState(() => _balance = s.balance) : null,
              onError: (_) {},
            );
      }
    });
    _searchController.addListener(() {
      _filterVariants(_searchController.text);
    });
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  /// Staff may not edit prices (company setting): list prices, no discounts.
  bool get _fixedPrice => !ref.read(settingsProvider).staffCanEditPrice;

  List<_ProductVariant> _buildVariants(List<Product> products) {
    return [
      for (final p in products)
        if (p.subtypes.isEmpty) _ProductVariant(p, null) else for (final u in p.subtypes) _ProductVariant(p, u),
    ];
  }

  /// The shop's price for a unit: its price list's, else the unit's own.
  double? _listPriceFor(_ProductVariant v) {
    final unit = v.unit;
    if (unit == null) return null;
    final list = ref.read(priceListProvider.notifier).byId(widget.shop.priceListId);
    return list == null ? unit.price : list.priceFor(unit.subItemId, unit.price);
  }

  /// The lines after trade schemes (core/schemes.dart mirrors the server):
  /// the paid lines in order, then any free lines.
  SchemeResult _schemed() {
    final fixed = _fixedPrice;
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final book = ref.read(schemeBookProvider);
    return applySchemes(
      [
        for (final i in _orderItems.values)
          () {
            final m = i.toMoneyLine(fixedPrice: fixed);
            return SchemeLine(
              productId: i.variant.product.productId ?? 0,
              subItemId: i.variant.unit?.subItemId,
              quantity: m.quantity,
              looseQty: m.looseQty,
              qtyPerBox: m.qtyPerBox,
              price: m.price,
              discountPct: m.discountPct,
              discountAmount: m.discountAmount,
            );
          }(),
      ],
      book.schemes,
      date: nowIst().toIso8601String().substring(0, 10),
      regionId: widget.shop.regionId,
      outletType: widget.shop.type,
      units: book.units,
      orderDiscountPct: fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      orderDiscountAmount: fixed || _orderDiscountIsPct ? 0 : orderDiscount,
    );
  }

  /// The product of a free line (for its name and tax), from the loaded catalogue.
  _ProductVariant? _variantOf(SchemeLine l) {
    for (final v in _allVariants) {
      if (v.product.productId == l.productId && v.unit?.subItemId == l.subItemId) return v;
    }
    return null;
  }

  /// The order as the server will price it (core/money.dart mirrors it).
  PricedOrder _priced() {
    final s = _schemed();
    return priceOrder(
      [
        for (final l in s.lines)
          () {
            final p = _variantOf(l)?.product;
            return moneyLineOf(l, taxRate: p?.taxRate, inclusive: p?.priceInclusiveTax ?? false);
          }(),
      ],
      gst: ref.read(settingsProvider).gstEnabled,
      discountPct: s.orderDiscountPct,
      discountAmount: s.orderDiscountAmount,
    );
  }

  void _filterVariants(String query) {
    setState(() {
      _filteredVariants = query.isEmpty
          ? _allVariants
          : _allVariants
              .where((v) =>
                  v.displayLabel.toLowerCase().contains(query.toLowerCase()))
              .toList();
    });
  }

  void _toggleVariant(_ProductVariant v) {
    setState(() {
      if (_selectedKeys.contains(v.uniqueKey)) {
        _selectedKeys.remove(v.uniqueKey);
        _orderItems[v.uniqueKey]?.dispose();
        _orderItems.remove(v.uniqueKey);
      } else {
        _selectedKeys.add(v.uniqueKey);
        _orderItems[v.uniqueKey] = _TempOrderItem(v, _listPriceFor(v));
      }
    });
  }

  void _removeItem(String key) {
    setState(() {
      _selectedKeys.remove(key);
      _orderItems[key]?.dispose();
      _orderItems.remove(key);
    });
  }

  void _goToStep2() {
    if (_selectedKeys.isEmpty) {
      _showError('Please select at least one product');
      return;
    }
    setState(() => _showProductList = false);
    _tabController.animateTo(1);
  }

  void _goToStep1() {
    setState(() => _showProductList = true);
    _tabController.animateTo(0);
  }

  /// Null when the lines can be ordered or sold, else why not (shown).
  bool _linesOk() {
    if (_orderItems.isEmpty) {
      _showError('Please select at least one product');
      return false;
    }
    for (final item in _orderItems.values) {
      final problem = item.problem(fixedPrice: _fixedPrice);
      if (problem != null) {
        _showError(problem);
        return false;
      }
    }
    return true;
  }

  /// Van sale: invoice at the shop with the next number from this phone's
  /// series; queued and sent when online (the server records it delivered).
  Future<void> _sellNow() async {
    if (!_linesOk()) return;
    if ((widget.shop.shopId ?? 0) == 0) {
      _showError('Sync this shop first, then sell.');
      return;
    }
    final settings = ref.read(settingsProvider);
    final fixed = _fixedPrice;
    final priced = _priced();
    final total = priced.total + roundOff(priced.total, settings.roundOffEnabled);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sell now?'),
        content: Text('Invoice ${widget.shop.shopName ?? ''} for ₹${toRupees(total).toStringAsFixed(2)}. '
            'An invoice cannot be edited later.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sell')),
        ],
      ),
    );
    if (ok != true) return;

    final invoices = ref.read(invoiceProvider.notifier);
    final String invoiceNo;
    try {
      invoiceNo = await invoices.takeNextNumber();
    } catch (e) {
      _showError(e is StateError ? e.message : '$e');
      return;
    }
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final notes = _notesController.text.trim();
    final date = nowIst().toIso8601String().substring(0, 10);
    final payload = <String, dynamic>{
      'client_invoice_id': const Uuid().v4(),
      'invoice_no': invoiceNo,
      'invoice_date': date,
      'sold_at': DateTime.now().toUtc().toIso8601String(),
      'shop_id': widget.shop.shopId,
      'discount_pct': fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      'discount_amount': fixed || _orderDiscountIsPct ? 0 : orderDiscount,
      if (notes.isNotEmpty) 'notes': notes,
      'client_total': toRupees(total),
      'items': [
        for (final l in _orderItems.values)
          {
            'product_id': l.variant.product.productId,
            'sub_item_id': l.variant.unit?.subItemId,
            'quantity': l.quantity,
            'loose_qty': l.toMoneyLine(fixedPrice: fixed).looseQty,
            'price': l.toMoneyLine(fixedPrice: fixed).price,
            'discount_pct': l.toMoneyLine(fixedPrice: fixed).discountPct,
            'discount_amount': l.toMoneyLine(fixedPrice: fixed).discountAmount,
            // The GST snapshot printed on the invoice.
            if (settings.gstEnabled) 'tax_rate': l.variant.product.taxRate,
            if (settings.gstEnabled) 'hsn_code': l.variant.product.hsnCode,
          },
      ],
    };
    await invoices.queueVanSale(QueuedInvoice(
      localId: payload['client_invoice_id'] as String,
      invoiceNo: invoiceNo,
      shopName: widget.shop.shopName,
      invoiceDate: date,
      total: toRupees(total),
      payload: payload,
      status: 'pending',
    ));

    // Printed at the shop from the phone's figures (the server's will match),
    // with any free lines the schemes add (the server adds the same).
    final lines = _orderItems.values.toList();
    final freeLines = _schemed().lines.where((l) => l.free).toList();
    final invoice = Invoice.fromPriced(
      invoiceNo: invoiceNo,
      invoiceDate: date,
      shopId: widget.shop.shopId!,
      shopName: widget.shop.shopName,
      buyerGstin: widget.shop.gstin,
      buyerAddress: widget.shop.address,
      buyerMobile: widget.shop.mobileNo,
      priced: priced,
      gst: settings.gstEnabled,
      interstate: isInterState(settings.stateCode, widget.shop.stateCode),
      roundOffEnabled: settings.roundOffEnabled,
      items: [
        for (var i = 0; i < lines.length; i++)
          InvoiceItem(
            productName: lines[i].variant.product.productName,
            measuringUnit: lines[i].variant.unit?.measuringUnit,
            availableUnit: lines[i].variant.unit?.availableUnit,
            mrp: lines[i].variant.unit?.mrp,
            quantity: lines[i].quantity,
            looseQty: lines[i].toMoneyLine(fixedPrice: fixed).looseQty,
            qtyPerBox: lines[i].variant.quantityPerBox,
            price: lines[i].toMoneyLine(fixedPrice: fixed).price.toDouble(),
            discountAmount: toRupees(priced.lines[i].lineDiscount + priced.lines[i].orderDiscount),
            taxRate: settings.gstEnabled ? lines[i].variant.product.taxRate : null,
            hsnCode: settings.gstEnabled ? lines[i].variant.product.hsnCode : null,
            taxableAmount: toRupees(priced.lines[i].taxable),
            taxAmount: toRupees(priced.lines[i].tax),
            totalPrice: toRupees(priced.lines[i].total),
          ),
        for (final f in freeLines)
          InvoiceItem(
            productName: '${_variantOf(f)?.product.productName ?? 'Free'} (free)',
            measuringUnit: _variantOf(f)?.unit?.measuringUnit,
            availableUnit: _variantOf(f)?.unit?.availableUnit,
            quantity: f.quantity,
            looseQty: 0,
            qtyPerBox: f.qtyPerBox,
            price: 0,
            discountAmount: 0,
            taxRate: settings.gstEnabled ? _variantOf(f)?.product.taxRate : null,
            hsnCode: settings.gstEnabled ? _variantOf(f)?.product.hsnCode : null,
            taxableAmount: 0,
            taxAmount: 0,
            totalPrice: 0,
          ),
      ],
    );
    if (mounted) await openInvoicePrint(context, ref, invoice);
    await _finish(_orderItems.length, toRupees(total), invoiceNo: invoiceNo);
  }

  /// Keeps the lines as a quotation for the shop (online; Phase 8). The
  /// visit stays open: the SO can still place an order.
  Future<void> _saveQuotation() async {
    if (!_linesOk()) return;
    if ((widget.shop.shopId ?? 0) == 0) {
      _showError('Sync this shop first, then make a quotation.');
      return;
    }
    final fixed = _fixedPrice;
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final notes = _notesController.text.trim();
    await saveQuotation(context, ref, {
      'shop_id': widget.shop.shopId,
      'discount_pct': fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      'discount_amount': fixed || _orderDiscountIsPct ? 0 : orderDiscount,
      if (notes.isNotEmpty) 'notes': notes,
      'items': [
        for (final l in _orderItems.values)
          {
            'product_id': l.variant.product.productId,
            'sub_item_id': l.variant.unit?.subItemId,
            'quantity': l.quantity,
            'loose_qty': l.toMoneyLine(fixedPrice: fixed).looseQty,
            'price': l.toMoneyLine(fixedPrice: fixed).price,
            'discount_pct': l.toMoneyLine(fixedPrice: fixed).discountPct,
            'discount_amount': l.toMoneyLine(fixedPrice: fixed).discountAmount,
          },
      ],
    });
  }

  Future<void> _submitOrder() async {
    if (!_linesOk()) return;
    final fixed = _fixedPrice;

    // Priced here exactly as the server will (core/money.dart); the server
    // still recomputes and keeps its own figures.
    final lines = _orderItems.values.toList();
    final priced = _priced();
    final orderItems = [
      for (var i = 0; i < lines.length; i++)
        OrderItem(
          productName: lines[i].variant.displayLabel,
          productId: lines[i].variant.product.productId!,
          subItemId: lines[i].variant.unit?.subItemId,
          productUnit: lines[i].variant.unit?.label ?? '',
          measuringUnit: lines[i].variant.unit?.measuringUnit,
          price: lines[i].toMoneyLine(fixedPrice: fixed).price.toDouble(),
          quantity: lines[i].quantity,
          looseQty: lines[i].toMoneyLine(fixedPrice: fixed).looseQty,
          qtyPerBox: lines[i].variant.quantityPerBox,
          discountPct: lines[i].toMoneyLine(fixedPrice: fixed).discountPct.toDouble(),
          discountAmount: lines[i].toMoneyLine(fixedPrice: fixed).discountAmount.toDouble(),
          discountTotal: toRupees(priced.lines[i].lineDiscount + priced.lines[i].orderDiscount),
          taxRate: ref.read(settingsProvider).gstEnabled ? lines[i].variant.product.taxRate : null,
          taxAmount: toRupees(priced.lines[i].tax),
          totalPrice: toRupees(priced.lines[i].total),
        ),
    ];

    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final notes = _notesController.text.trim();
    final now = DateTime.now().toLocal().toIso8601String();
    final order = Order(
      localOrderId: const Uuid().v4(),
      ownerName: widget.shop.ownerName,
      mobileNo: widget.shop.mobileNo,
      shopNamep: widget.shop.shopName,
      employeeId: ref.read(adminloginViewModelProvider).userId,
      shopId: widget.shop.shopId ?? 0,
      orderDate: now,
      items: orderItems,
      companyId: ref.read(adminloginViewModelProvider).companyId,
      totalPrice: toRupees(priced.total),
      subtotal: toRupees(priced.subtotal),
      discountTotal: toRupees(priced.discount),
      taxAmount: toRupees(priced.tax),
      discountPct: fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      discountAmount: fixed || _orderDiscountIsPct ? 0 : orderDiscount,
      notes: notes.isEmpty ? null : notes,
    );

    await ref.read(ordersViewModelProvider.notifier).addOrderLineItem(order);
    await _finish(order.items.length, order.totalPrice);
  }

  /// Closes the visit and shows the result.
  Future<void> _finish(int itemCount, double total, {String? invoiceNo}) async {
    final now = DateTime.now().toLocal().toIso8601String();
    setState(() {
      _visit = VisitPayload(
        localId: _visit.localId,
        shopId: _visit.shopId,
        employeeId: _visit.employeeId,
        lat: _visit.lat,
        lng: _visit.lng,
        accuracy: _visit.accuracy,
        capturedAt: _visit.capturedAt,
        punchIn: _visit.capturedAt!.toIso8601String(),
        punchOut: now,
      );
    });

    await ref.read(visitViewModelProvider.notifier).addVisit(_visit);
    await ref.read(ordersViewModelProvider.notifier).countTodayOrders();

    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SuccessDialog(
        shopName: widget.shop.shopName ?? '',
        itemCount: itemCount,
        total: total,
        invoiceNo: invoiceNo,
        onDone: () {
          Navigator.pop(context);
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(
                builder: (_) => const MainNavigationScreen(initialIndex: 1)),
            (route) => false,
          );
        },
      ),
    );
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: _AppColors.red,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.all(16),
    ));
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(productViewModelProvider);
    return Scaffold(
      backgroundColor: _AppColors.white,
      appBar: AppBar(
        backgroundColor: _AppColors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: _AppColors.textDark),
          onPressed: _showProductList
              ? () => Navigator.pop(context)
              : _goToStep1,
        ),
        title: const Text(
          'Create Order',
          style: TextStyle(
              color: _AppColors.textDark,
              fontSize: 18,
              fontWeight: FontWeight.w600),
        ),
        actions: [
          if (!_showProductList)
            IconButton(
              tooltip: 'Save as quotation',
              icon: const Icon(Icons.request_quote_outlined, color: _AppColors.textDark),
              onPressed: _orderItems.isEmpty ? null : _saveQuotation,
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(35),
          child: _StepIndicator(
            currentStep: _showProductList ? 0 : 1,
          ),
        ),
      ),
      body: state.isLoading
          ? const _Loader()
          : state.productList!.when(
              data: (products) {
                if (_allVariants.isEmpty) {
                  _allVariants = _buildVariants(products);
                  _filteredVariants = _allVariants;
                }
                return _showProductList
                    ? _buildStep1()
                    : _buildStep2();
              },
              loading: () => const _Loader(),
              error: (err, _) => _buildError(err),
            ),
    );
  }

  // ── Step 1: Select Products ────────────────────────────────────────────────

  Widget _buildStep1() {
    return Column(
      children: [
        // Shop header + search
        Container(
          color: _AppColors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            children: [
              // _ShopHeader(shop: widget.shop),
              // const SizedBox(height: 2),
              _buildSearchBar(),
            ],
          ),
        ),
        const Divider(height: 1, color: _AppColors.border),

        // Product list
        Expanded(
          child: _filteredVariants.isEmpty
              ? Center(
                  child: Text(
                    'No products found',
                    style: TextStyle(color: _AppColors.textGray, fontSize: 14),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 100),
                  itemCount: _filteredVariants.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: _AppColors.border),
                  itemBuilder: (_, i) {
                    final v = _filteredVariants[i];
                    final isSelected = _selectedKeys.contains(v.uniqueKey);
                    return _ProductSelectRow(
                      variant: v,
                      isSelected: isSelected,
                      onTap: () => _toggleVariant(v),
                      showStock: ref.watch(settingsProvider).inventoryEnabled,
                    );
                  },
                ),
        ),

        // Bottom bar
        _buildStep1BottomBar(),
      ],
    );
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _searchController,
      style: const TextStyle(fontSize: 14, color: _AppColors.textDark),
      decoration: InputDecoration(
        hintText: 'Search product...',
        hintStyle: const TextStyle(color: _AppColors.iconGray, fontSize: 14),
        prefixIcon: const Icon(Icons.search_rounded,
            size: 20, color: _AppColors.iconGray),
        suffixIcon: ValueListenableBuilder(
          valueListenable: _searchController,
          builder: (_, value, __) => value.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded,
                      size: 18, color: _AppColors.iconGray),
                  onPressed: () => _searchController.clear(),
                  splashRadius: 16,
                )
              : const SizedBox.shrink(),
        ),
        filled: true,
        fillColor: _AppColors.bgLight,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _AppColors.border)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _AppColors.border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide:
                const BorderSide(color: _AppColors.orange, width: 1.5)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  Widget _buildStep1BottomBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      decoration: const BoxDecoration(
        color: _AppColors.white,
        border: Border(top: BorderSide(color: _AppColors.border)),
      ),
      child: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Selected',
                      style: TextStyle(
                          fontSize: 12, color: _AppColors.textGray)),
                  Text(
                    '${_selectedKeys.length} product${_selectedKeys.length == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: _AppColors.textDark),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ElevatedButton(
                onPressed: _goToStep2,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _AppColors.orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                  textStyle: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Text('Next'),
                    SizedBox(width: 6),
                    Icon(Icons.arrow_forward_rounded, size: 18),
                  ],
                ),
              ),
            ),
          ],
        ),


      ),
    );
  }

  // ── Step 2: Set Price & Quantity ───────────────────────────────────────────

  Widget _buildStep2() {
    final items = _orderItems.entries.toList();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = bottomInset > 0;
    final fixed = _fixedPrice;
    final priced = _priced();

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset + 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Set Price & Quantity',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _AppColors.textDark),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: _AppColors.orangeLight, borderRadius: BorderRadius.circular(20)),
                      child: Text('${items.length}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _AppColors.orange)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  fixed
                      ? 'Prices come from the price list. Enter the quantity for each product.'
                      : 'Enter price, quantity and any discount for each product',
                  style: const TextStyle(fontSize: 13, color: _AppColors.textGray),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < items.length; i++)
                  _EditableOrderRow(
                    item: items[i].value,
                    lineTotal: toRupees(priced.lines[i].total),
                    lineTax: toRupees(priced.lines[i].tax),
                    fixedPrice: fixed,
                    onRemove: () => _removeItem(items[i].key),
                    onChanged: () => setState(() {}),
                  ),
                const SizedBox(height: 8),
                if (!fixed) _buildOrderDiscount(),
                const SizedBox(height: 12),
                TextField(
                  controller: _notesController,
                  maxLength: 500,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 13, color: _AppColors.textDark),
                  decoration: InputDecoration(
                    labelText: 'Notes (optional)',
                    filled: true,
                    fillColor: _AppColors.bgLight,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                ),
                _buildSummary(priced),
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
        if (!isKeyboardOpen) _buildStep2BottomBar(priced),
      ],
    );
  }

  Widget _buildOrderDiscount() {
    return Row(children: [
      const Expanded(
        child: Text('Order discount', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _AppColors.textDark)),
      ),
      SizedBox(
        width: 90,
        child: _CompactInputField(
          controller: _orderDiscountController,
          hint: '0',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))],
          onChanged: (_) => setState(() {}),
        ),
      ),
      const SizedBox(width: 8),
      _PctRupeeToggle(
        isPct: _orderDiscountIsPct,
        onChanged: (v) => setState(() => _orderDiscountIsPct = v),
      ),
    ]);
  }

  Widget _buildSummary(PricedOrder p) {
    Widget row(String label, String value, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: bold ? _AppColors.textDark : _AppColors.textGray))),
            Text(value, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: _AppColors.textDark)),
          ]),
        );
    String money(int paise) => '₹${toRupees(paise).toStringAsFixed(2)}';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _AppColors.bgLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _AppColors.border),
      ),
      child: Column(children: [
        row('Subtotal', money(p.subtotal)),
        if (p.discount > 0) row('Discount', '− ${money(p.discount)}'),
        // Trade schemes (Phase 9): set by the company, applied on the server too.
        for (final s in _schemed().applied)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              const Icon(Icons.local_offer_outlined, size: 14, color: _AppColors.orange),
              const SizedBox(width: 6),
              Expanded(child: Text(s.name, style: const TextStyle(fontSize: 12, color: _AppColors.orange, fontWeight: FontWeight.w600))),
            ]),
          ),
        for (final f in _schemed().lines.where((l) => l.free))
          row('Free: ${_variantOf(f)?.displayLabel ?? 'item'}', f.qtyPerBox == null ? '× ${f.quantity}' : '× ${f.quantity} box'),
        if (p.tax > 0) row('GST', money(p.tax)),
        const Divider(height: 12, color: _AppColors.border),
        row('Total', money(p.total), bold: true),
        // Stock on: lines asking for more than the (cached) stock. A warning only.
        if (ref.watch(settingsProvider).inventoryEnabled)
          for (final i in _orderItems.values)
            if (i.variant.unit?.stockQty != null &&
                unitsOf(i.quantity, i.toMoneyLine(fixedPrice: false).looseQty, i.variant.quantityPerBox) > i.variant.unit!.stockQty!)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${i.variant.displayLabel}: only ${piecesLabel(i.variant.unit!.stockQty!, i.variant.quantityPerBox)} in stock.',
                  style: const TextStyle(fontSize: 12, color: _AppColors.red, fontWeight: FontWeight.w600),
                ),
              ),
        if (_balance != null && _balance! + toRupees(p.total) > widget.shop.creditLimit!)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Over the credit limit: the shop owes ₹${_balance!.toStringAsFixed(2)} '
              '(limit ₹${widget.shop.creditLimit!.toStringAsFixed(2)}).',
              style: const TextStyle(fontSize: 12, color: _AppColors.red, fontWeight: FontWeight.w600),
            ),
          ),
      ]),
    );
  }

  Widget _buildStep2BottomBar(PricedOrder priced) {
    final isSubmitDisabled = _orderItems.isEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      decoration: const BoxDecoration(
        color: _AppColors.white,
        border: Border(top: BorderSide(color: _AppColors.border)),
      ),
      child: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Total', style: TextStyle(fontSize: 12, color: _AppColors.textGray)),
                  Text(
                    '₹${toRupees(priced.total).toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _AppColors.textDark),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            if (ref.watch(settingsProvider).vanSalesEnabled) ...[
              OutlinedButton(
                onPressed: isSubmitDisabled ? null : _sellNow,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _AppColors.orange,
                  side: const BorderSide(color: _AppColors.orange),
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                child: const Text('Sell now'),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: ElevatedButton(
                onPressed: isSubmitDisabled ? null : _submitOrder,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _AppColors.orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                child: const Text('Submit Order'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(Object error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline,
                size: 56, color: _AppColors.iconGray.withOpacity(0.5)),
            const SizedBox(height: 16),
            const Text('Failed to load products',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: _AppColors.textDark)),
            const SizedBox(height: 8),
            Text(error.toString(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 14, color: _AppColors.textGray)),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => ref
                  .read(productViewModelProvider.notifier)
                  .fetchProductList(
                      ref.read(adminloginViewModelProvider).companyId ?? ''),
              style: ElevatedButton.styleFrom(
                backgroundColor: _AppColors.orange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                    horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                elevation: 0,
              ),
              child: const Text('Retry',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    _orderDiscountController.dispose();
    _notesController.dispose();
    for (final item in _orderItems.values) {
      item.dispose();
    }
    super.dispose();
  }
}

// ── Step Indicator ────────────────────────────────────────────────────────────

class _StepIndicator extends StatelessWidget {
  final int currentStep;
  const _StepIndicator({required this.currentStep});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Row(
        children: [
          _StepChip(
              number: 1,
              label: 'Select Products',
              isActive: currentStep == 0,
              isDone: currentStep > 0),
          Expanded(
            child: Container(
              height: 2,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: currentStep > 0 ? _AppColors.orange : _AppColors.border,
            ),
          ),
          _StepChip(
              number: 2,
              label: 'Set Price & Qty',
              isActive: currentStep == 1,
              isDone: false),
        ],
      ),
    );
  }
}

class _StepChip extends StatelessWidget {
  final int number;
  final String label;
  final bool isActive;
  final bool isDone;

  const _StepChip(
      {required this.number,
      required this.label,
      required this.isActive,
      required this.isDone});

  @override
  Widget build(BuildContext context) {
    final color = (isActive || isDone) ? _AppColors.orange : _AppColors.iconGray;
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: (isActive || isDone) ? _AppColors.orange : _AppColors.border,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: isDone
                ? const Icon(Icons.check, size: 13, color: Colors.white)
                : Text(
                    '$number',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: (isActive || isDone)
                            ? Colors.white
                            : _AppColors.textGray),
                  ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
              fontSize: 12,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
              color: color),
        ),
      ],
    );
  }
}

// ── Product Select Row (Step 1) ───────────────────────────────────────────────

class _ProductSelectRow extends StatelessWidget {
  final _ProductVariant variant;
  final bool isSelected;
  final VoidCallback onTap;

  const _ProductSelectRow(
      {required this.variant,
      required this.isSelected,
      required this.onTap,
      this.showStock = false});

  /// Stock is on: show what the catalogue copy says is in stock.
  final bool showStock;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        color: isSelected ? _AppColors.orangeLight : _AppColors.white,
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: isSelected ? _AppColors.orange : Colors.transparent,
                border: Border.all(
                    color:
                        isSelected ? _AppColors.orange : _AppColors.iconGray,
                    width: 1.5),
                borderRadius: BorderRadius.circular(5),
              ),
              child: isSelected
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  variant.displayLabel,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                      color: _AppColors.textDark),
                ),
                if (showStock && variant.unit?.stockQty != null)
                  Text(
                    'In stock: ${piecesLabel(variant.unit!.stockQty!, variant.quantityPerBox)}',
                    style: TextStyle(
                        fontSize: 12,
                        color: variant.unit!.stockQty! <= 0 ? _AppColors.red : _AppColors.textGray),
                  ),
              ]),
            ),
            if (variant.quantityPerBox != null &&
                variant.quantityPerBox! > 0) ...[
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _AppColors.bgLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _AppColors.border),
                ),
                child: Text(
                  '${variant.quantityPerBox} per box',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _AppColors.textGray,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Editable Order Row (Step 2) ───────────────────────────────────────────────

/// One order line: price (read-only when staff may not edit prices), boxes,
/// loose pieces (when the unit has a box size) and the line's discount.
/// [lineTotal] and [lineTax] come from core/money.dart.
class _EditableOrderRow extends StatelessWidget {
  final _TempOrderItem item;
  final double lineTotal;
  final double lineTax;
  final bool fixedPrice;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  const _EditableOrderRow({
    required this.item,
    required this.lineTotal,
    required this.lineTax,
    required this.fixedPrice,
    required this.onRemove,
    required this.onChanged,
  });

  static final _decimal = [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))];
  static final _digits = [FilteringTextInputFormatter.digitsOnly];

  Widget _field(String label, Widget input) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 11, color: _AppColors.textGray)),
          const SizedBox(height: 3),
          input,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final qpb = item.variant.quantityPerBox;
    final priceLocked = fixedPrice && item.listPrice != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _AppColors.border),
      ),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: Text(item.variant.displayLabel,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _AppColors.textDark)),
          ),
          if (qpb != null)
            Text('$qpb / box  ', style: const TextStyle(fontSize: 11, color: _AppColors.textGray)),
          GestureDetector(
            onTap: onRemove,
            child: const Icon(Icons.delete_outline, size: 18, color: _AppColors.red),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          _field(
            qpb != null ? 'Price / box' : 'Price',
            priceLocked
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text('₹${item.listPrice!.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  )
                : _CompactInputField(
                    controller: item.priceController,
                    hint: '0.00',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: _decimal,
                    onChanged: (_) => onChanged(),
                  ),
          ),
          const SizedBox(width: 8),
          _field(
            qpb != null ? 'Boxes' : 'Qty',
            _CompactInputField(
              controller: item.quantityController,
              hint: '0',
              keyboardType: TextInputType.number,
              inputFormatters: _digits,
              onChanged: (_) => onChanged(),
            ),
          ),
          if (qpb != null) ...[
            const SizedBox(width: 8),
            _field(
              'Pieces',
              _CompactInputField(
                controller: item.looseController,
                hint: '0',
                keyboardType: TextInputType.number,
                inputFormatters: _digits,
                onChanged: (_) => onChanged(),
              ),
            ),
          ],
        ]),
        if (!fixedPrice) ...[
          const SizedBox(height: 8),
          Row(children: [
            const Text('Discount', style: TextStyle(fontSize: 12, color: _AppColors.textGray)),
            const SizedBox(width: 8),
            SizedBox(
              width: 80,
              child: _CompactInputField(
                controller: item.discountController,
                hint: '0',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: _decimal,
                onChanged: (_) => onChanged(),
              ),
            ),
            const SizedBox(width: 8),
            _PctRupeeToggle(
              isPct: item.discountIsPct,
              onChanged: (v) {
                item.discountIsPct = v;
                onChanged();
              },
            ),
          ]),
        ],
        const SizedBox(height: 8),
        Row(children: [
          if (lineTax > 0)
            Text('incl. GST ₹${lineTax.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 11, color: _AppColors.textGray)),
          const Spacer(),
          Text('₹${lineTotal.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _AppColors.green)),
        ]),
      ]),
    );
  }
}

/// "%" / "₹" switch for a discount.
class _PctRupeeToggle extends StatelessWidget {
  final bool isPct;
  final ValueChanged<bool> onChanged;
  const _PctRupeeToggle({required this.isPct, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return ToggleButtons(
      isSelected: [isPct, !isPct],
      onPressed: (i) => onChanged(i == 0),
      borderRadius: BorderRadius.circular(8),
      constraints: const BoxConstraints(minHeight: 34, minWidth: 34),
      selectedColor: Colors.white,
      fillColor: _AppColors.orange,
      children: const [Text('%'), Text('₹')],
    );
  }
}

class _CompactInputField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final TextInputType keyboardType;
  final List<TextInputFormatter> inputFormatters;
  final ValueChanged<String> onChanged;

  const _CompactInputField({
    required this.controller,
    required this.hint,
    required this.keyboardType,
    required this.inputFormatters,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 13, color: _AppColors.textDark),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle:
            const TextStyle(color: _AppColors.iconGray, fontSize: 13),
        filled: true,
        fillColor: _AppColors.bgLight,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _AppColors.border)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _AppColors.border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide:
                const BorderSide(color: _AppColors.orange, width: 1.5)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        isDense: true,
      ),
    );
  }
}

// ── Shared Sub-widgets ────────────────────────────────────────────────────────

class _Loader extends StatelessWidget {
  const _Loader();
  @override
  Widget build(BuildContext context) => const Center(
        child: CircularProgressIndicator(
            color: _AppColors.orange, strokeWidth: 2.5),
      );
}


class _SuccessDialog extends StatelessWidget {
  final String shopName;
  final int itemCount;
  final double total;
  /// A van sale's invoice number; null for an order.
  final String? invoiceNo;
  final VoidCallback onDone;

  const _SuccessDialog({
    required this.shopName,
    required this.itemCount,
    required this.total,
    this.invoiceNo,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      contentPadding: const EdgeInsets.all(24),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _AppColors.green.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_circle,
                color: _AppColors.green, size: 44),
          ),
          const SizedBox(height: 16),
          Text(invoiceNo == null ? 'Order Submitted' : 'Invoice $invoiceNo',
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: _AppColors.textDark)),
          const SizedBox(height: 6),
          Text(shopName,
              style:
                  const TextStyle(fontSize: 14, color: _AppColors.textGray),
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _AppColors.border),
            ),
            child: Column(children: [
              _row('Items', '$itemCount'),
              const SizedBox(height: 8),
              _row('Total', '₹${total.toStringAsFixed(2)}',
                  valueStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _AppColors.green)),
            ]),
          ),
        ],
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: onDone,
            style: ElevatedButton.styleFrom(
              backgroundColor: _AppColors.orange,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              elevation: 0,
              textStyle: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600),
            ),
            child: const Text('Done'),
          ),
        ),
      ],
    );
  }

  Widget _row(String label, String value, {TextStyle? valueStyle}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(
                color: _AppColors.textGray, fontSize: 14)),
        Text(value,
            style: valueStyle ??
                const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _AppColors.textDark,
                    fontSize: 14)),
      ],
    );
  }
}
