import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/core/once.dart';
import 'package:order_booking_app/widgets/delivery_date.dart';
import 'package:order_booking_app/core/schemes.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/screens/admin_screen/invoices_screen.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/models/visite.dart';
import 'package:order_booking_app/presentation/controllers/sync_controller.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/employee_screen/main_navigation_screen.dart';
import 'package:order_booking_app/screens/quotations_screen.dart';
import 'package:order_booking_app/screens/payment_sheet.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:url_launcher/url_launcher.dart';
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

/// Which quantities of a line: all that was asked, what is given now (van
/// sale), or what is held for the next visit (the rest).
enum _Part { all, now, held }

/// A line of the sale. Its count is typed in the product's row; "This sale"
/// adds pieces, price, discount and, on a van sale, what is given now.
class _TempOrderItem {
  final _ProductVariant variant;
  /// The order's price for the unit (its price list, else unit price); null
  /// = none. Changes with the order's price list.
  double? listPrice;
  /// The count box of the product's row (boxes, or pieces without a box size);
  /// a free line's own.
  final TextEditingController quantityController;
  /// Given free by hand ("Add free item"): price 0, no discount.
  final bool free;
  final priceController = TextEditingController();
  final looseController = TextEditingController();
  final discountController = TextEditingController();
  /// Given now (van sale); both blank = all that was asked.
  final giveController = TextEditingController();
  final giveLooseController = TextEditingController();
  bool discountIsPct = true;

  _TempOrderItem(this.variant, this.listPrice, this.quantityController, {this.free = false}) {
    if (listPrice != null) priceController.text = listPrice!.toStringAsFixed(2);
  }

  double get price => double.tryParse(priceController.text) ?? 0;
  int get quantity => int.tryParse(quantityController.text) ?? 0;
  int get looseQty => int.tryParse(looseController.text) ?? 0;
  double get discount => double.tryParse(discountController.text) ?? 0;

  /// Loose pieces count only with a box size.
  int get _loose => variant.quantityPerBox == null ? 0 : looseQty;

  bool get inSale => quantity > 0 || _loose > 0;

  /// Given now: blank means all that was asked.
  ({int quantity, int loose}) get now {
    if (giveController.text.trim().isEmpty && giveLooseController.text.trim().isEmpty) {
      return (quantity: quantity, loose: _loose);
    }
    return (
      quantity: int.tryParse(giveController.text) ?? 0,
      loose: variant.quantityPerBox == null ? 0 : int.tryParse(giveLooseController.text) ?? 0,
    );
  }

  /// Held for the next visit; null when more is given than asked.
  ({int quantity, int loose})? get held => heldOf(quantity, _loose, now.quantity, now.loose, variant.quantityPerBox);

  ({int quantity, int loose}) _of(_Part part) => switch (part) {
        _Part.all => (quantity: quantity, loose: _loose),
        _Part.now => now,
        _Part.held => held ?? (quantity: 0, loose: 0),
      };

  /// That part of the line has something in it.
  bool has(_Part part) {
    final q = _of(part);
    return q.quantity > 0 || q.loose > 0;
  }

  /// For core/money.dart. [fixedPrice]: staff may not edit prices, so the
  /// list price and no discount (what the server will do anyway).
  MoneyLine toMoneyLine({required bool fixedPrice, _Part part = _Part.all}) {
    final q = _of(part);
    return MoneyLine(
      price: free ? 0 : (fixedPrice && listPrice != null ? listPrice! : price),
      quantity: q.quantity,
      looseQty: q.loose,
      qtyPerBox: variant.quantityPerBox,
      discountPct: free || fixedPrice || !discountIsPct ? 0 : discount,
      // ponytail: a ₹ discount stays on what is given now, so a split line is
      // never discounted twice; share it out if held lines must carry a part.
      discountAmount: free || fixedPrice || discountIsPct || part == _Part.held ? 0 : discount,
      taxRate: variant.product.taxRate,
      inclusive: variant.product.priceInclusiveTax,
    );
  }

  /// Null when the line can be ordered, else why not.
  String? problem({required bool fixedPrice}) {
    final p = fixedPrice && listPrice != null ? listPrice! : price;
    if (!free && p <= 0) return 'Set a price for ${variant.displayLabel}';
    if (!inSale) return 'Set a quantity for ${variant.displayLabel}';
    final qpb = variant.quantityPerBox;
    if (qpb != null && (looseQty >= qpb || now.loose >= qpb)) {
      return 'Pieces must be fewer than a box ($qpb) for ${variant.displayLabel}';
    }
    if (held == null) return 'Give at most what was asked for ${variant.displayLabel}';
    return null;
  }

  /// The count box belongs to the product's row and is disposed with the
  /// form; a free line's is its own.
  void dispose() {
    for (final c in [priceController, looseController, discountController, giveController, giveLooseController]) {
      c.dispose();
    }
    if (free) quantityController.dispose();
  }
}

class OrderFormScreen extends ConsumerStatefulWidget {
  final ShopDetails shop;
  /// The visit at the shop; null for an order taken over a call (booked
  /// only, source 'phone', no visit recorded).
  final VisitPayload? visit;

  const OrderFormScreen({Key? key, required this.shop, this.visit})
      : super(key: key);

  @override
  ConsumerState<OrderFormScreen> createState() => _OrderFormScreenState();
}

class _OrderFormScreenState extends ConsumerState<OrderFormScreen> {
  final TextEditingController _searchController = TextEditingController();

  /// The count box of each product row built so far.
  final Map<String, TextEditingController> _counts = {};
  /// Lines, made on a product's first count (so they take the shop's price
  /// as loaded by then); in the sale while their count is above 0.
  final Map<String, _TempOrderItem> _orderItems = {};
  List<_ProductVariant> _allVariants = [];
  List<_ProductVariant> _filteredVariants = [];
  /// The list [_allVariants] was built from. The form opens on the last copy
  /// and its refresh (stock, e.g. a van loaded since) replaces it.
  List<Product>? _catalogue;

  /// Products (type counts) or This sale (pieces, price, what is given now).
  bool _showProductList = true;

  // Order-level discount (% or ₹) and notes.
  final _orderDiscountController = TextEditingController();
  bool _orderDiscountIsPct = true;
  final _notesController = TextEditingController();
  /// A future order's delivery day ('YYYY-MM-DD'); null = none.
  String? _deliveryDate;
  /// The shop's balance from the server; null offline or without a credit limit.
  double? _balance;
  /// The shop's orders still to deliver (items held at earlier visits),
  /// offered in a banner; once added they move to [_closing], for this
  /// sale to close.
  List<Order> _held = [];
  List<Order> _closing = [];
  /// The order's price list (sent as price_list_id; 0 = unit prices).
  /// Starts as the shop's; any user may pick another for this order.
  late int _priceListId = widget.shop.priceListId ?? 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(productViewModelProvider.notifier).fetchProductList(
            ref.read(adminloginViewModelProvider).companyId ?? '',
          );
      // The shop's price list prices each unit (device copy works offline).
      ref.read(priceListProvider.notifier).load();
      // Trade schemes, so the form shows what the server will charge (Phase 9).
      ref.read(schemeBookProvider.notifier).load();
      final shopId = widget.shop.shopId ?? 0;
      // For the credit-limit warning (online only; it never blocks the order).
      if (widget.shop.creditLimit != null && shopId != 0) {
        ref.read(invoiceProvider.notifier).statement(shopId).then(
              (s) => mounted ? setState(() => _balance = s.balance) : null,
              onError: (_) {},
            );
      }
      // Items held for this shop at earlier visits (from the phone: offline too).
      if (_vanSales && shopId != 0) {
        ref.read(ordersViewModelProvider.notifier).openOrdersForShop(shopId).then(
              (o) => mounted ? setState(() => _held = o) : null,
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

  /// Selling from the van: at the shop only. A call is booked for later.
  bool get _vanSales => widget.visit != null && ref.read(settingsProvider).vanSalesEnabled;

  /// What the form totals: what is given now on a van sale, else everything.
  _Part get _shown => _vanSales ? _Part.now : _Part.all;

  /// The lines in the sale, in the order their counts were typed.
  List<_TempOrderItem> get _lines => [for (final i in _orderItems.values) if (i.inSale) i];

  List<_TempOrderItem> _linesOf(_Part part) => [for (final i in _lines) if (i.has(part)) i];

  TextEditingController _countFor(_ProductVariant v) => _counts.putIfAbsent(v.uniqueKey, TextEditingController.new);

  /// A count was typed in a product's row: the first one makes its line, and
  /// clearing it drops the line. (In This sale a cleared count keeps the line
  /// on screen, to be typed again.)
  void _countChanged(_ProductVariant v) {
    final c = _countFor(v);
    if ((int.tryParse(c.text) ?? 0) > 0) {
      _orderItems.putIfAbsent(v.uniqueKey, () => _TempOrderItem(v, _listPriceFor(v), c));
    } else if (_orderItems[v.uniqueKey]?.inSale == false) {
      _orderItems.remove(v.uniqueKey)?.dispose();
    }
    setState(() {});
  }

  List<_ProductVariant> _buildVariants(List<Product> products) {
    return [
      for (final p in products)
        if (p.subtypes.isEmpty) _ProductVariant(p, null) else for (final u in p.subtypes) _ProductVariant(p, u),
    ];
  }

  /// The order's price for a unit: its price list's, else the unit's own.
  double? _listPriceFor(_ProductVariant v) {
    final unit = v.unit;
    if (unit == null) return null;
    final list = ref.read(priceListProvider.notifier).byId(_priceListId);
    return list == null ? unit.price : list.priceFor(unit.subItemId, unit.price);
  }

  /// Another price list for this order: every priced line takes its price.
  void _setPriceList(int id) {
    setState(() {
      _priceListId = id;
      for (final i in _orderItems.values) {
        if (i.free || i.variant.unit == null) continue;
        i.listPrice = _listPriceFor(i.variant);
        if (i.listPrice != null) i.priceController.text = i.listPrice!.toStringAsFixed(2);
      }
    });
  }

  /// The unit's free line (its own key, so a unit can have a paid and a free
  /// line), made on first use.
  _TempOrderItem _freeLine(_ProductVariant v) =>
      _orderItems.putIfAbsent('free:${v.uniqueKey}', () => _TempOrderItem(v, null, TextEditingController(), free: true));

  /// "Add free item": pick any unit; it goes into the sale at price 0.
  Future<void> _pickFreeItem() async {
    var query = '';
    final v = await showModalBottomSheet<_ProductVariant>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) {
          final q = query.toLowerCase();
          final shown = [for (final v in _allVariants) if (v.displayLabel.toLowerCase().contains(q)) v];
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
            child: SizedBox(
              height: MediaQuery.of(c).size.height * 0.7,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: TextField(
                    autofocus: true,
                    onChanged: (s) => setSheet(() => query = s),
                    decoration: InputDecoration(
                      hintText: 'Search the free item...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20, color: _AppColors.iconGray),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text(shown[i].displayLabel, style: const TextStyle(fontSize: 14)),
                      onTap: () => Navigator.pop(c, shown[i]),
                    ),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
    if (v == null || !mounted) return;
    setState(() {
      final line = _freeLine(v);
      if (line.quantity == 0) line.quantityController.text = '1';
    });
  }

  /// [part] of the lines after trade schemes (core/schemes.dart mirrors the
  /// server): the paid lines in order, then any free lines.
  SchemeResult _schemed(_Part part) {
    final fixed = _fixedPrice;
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final book = ref.read(schemeBookProvider);
    return applySchemes(
      [
        for (final i in _linesOf(part))
          () {
            final m = i.toMoneyLine(fixedPrice: fixed, part: part);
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
      // A ₹ order discount stays on what is given now, as on a line.
      orderDiscountAmount: fixed || _orderDiscountIsPct || part == _Part.held ? 0 : orderDiscount,
    );
  }

  /// The product unit in the catalogue, or null when it is gone.
  _ProductVariant? _variant(int productId, int? subItemId) {
    for (final v in _allVariants) {
      if (v.product.productId == productId && v.unit?.subItemId == subItemId) return v;
    }
    return null;
  }

  /// The product of a free line (for its name and tax), from the loaded catalogue.
  _ProductVariant? _variantOf(SchemeLine l) => _variant(l.productId, l.subItemId);

  /// [part] of the order as the server will price it (core/money.dart mirrors it).
  PricedOrder _priced(_Part part) {
    final s = _schemed(part);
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
    setState(() => _filteredVariants = _matching(query));
  }

  List<_ProductVariant> _matching(String query) => query.isEmpty
      ? _allVariants
      : _allVariants
          .where((v) =>
              v.displayLabel.toLowerCase().contains(query.toLowerCase()))
          .toList();

  void _removeItem(String key) {
    setState(() {
      _counts[key]?.clear();
      _orderItems.remove(key)?.dispose();
    });
  }

  /// A held line this sale takes over: not a scheme's free line (the sale's
  /// own schemes add those again).
  static bool _takesOver(OrderItem i) => !(i.isFree && i.schemeId != null);

  /// The held items go into this sale at the price they were held at, added
  /// to any count already typed; one given free by hand stays free. This
  /// sale then closes those orders.
  void _addHeld() {
    var missing = 0;
    for (final o in _held) {
      for (final h in o.items) {
        if (!_takesOver(h)) continue;
        // Orders queued before the units fix stored 0 for "no unit".
        final v = _variant(h.productId, h.subItemId == 0 ? null : h.subItemId);
        if (v == null) {
          missing++;
          continue;
        }
        final item = h.isFree
            ? _freeLine(v)
            : _orderItems.putIfAbsent(v.uniqueKey, () => _TempOrderItem(v, _listPriceFor(v), _countFor(v)));
        final c = item.quantityController;
        final qpb = v.quantityPerBox;
        final units = unitsOf(item.quantity, item._loose, qpb) + unitsOf(h.quantity, qpb == null ? 0 : h.looseQty, qpb);
        c.text = '${qpb == null ? units : units ~/ qpb}';
        item.looseController.text = qpb == null || units % qpb == 0 ? '' : '${units % qpb}';
        if (item.free) continue;
        item.priceController.text = h.price.toStringAsFixed(2);
        if (h.discountPct > 0) {
          item.discountIsPct = true;
          item.discountController.text = '${h.discountPct}';
        }
      }
    }
    setState(() {
      _closing = _held;
      _held = [];
    });
    if (missing > 0) _showError('$missing held item(s) are no longer in the catalogue.');
  }

  /// True when the lines can be sold or ordered; else shows why not.
  bool _linesOk() {
    final lines = _lines;
    if (lines.isEmpty) {
      _showError('Type a count next to a product first');
      return false;
    }
    for (final item in lines) {
      final problem = item.problem(fixedPrice: _fixedPrice);
      if (problem != null) {
        _showError(problem);
        return false;
      }
    }
    return true;
  }

  /// A line as the API takes it ([tax]: the GST snapshot a van sale prints).
  Map<String, dynamic> _itemJson(_TempOrderItem l, _Part part, {bool tax = false}) {
    final m = l.toMoneyLine(fixedPrice: _fixedPrice, part: part);
    return {
      'product_id': l.variant.product.productId,
      'sub_item_id': l.variant.unit?.subItemId,
      'quantity': m.quantity,
      'loose_qty': m.looseQty,
      'price': m.price,
      'discount_pct': m.discountPct,
      'discount_amount': m.discountAmount,
      if (tax) 'tax_rate': l.variant.product.taxRate,
      if (tax) 'hsn_code': l.variant.product.hsnCode,
    };
  }

  /// Van sale: what is given now is invoiced at the shop with the next number
  /// from this phone's series and printed; queued and sent when online (the
  /// server records it delivered). What is not given stays booked for the
  /// next visit, and held orders added from the banner are closed by it.
  Future<void> _deliver() async {
    if (!_linesOk()) return;
    if ((widget.shop.shopId ?? 0) == 0) {
      _showError('Sync this shop first, then sell.');
      return;
    }
    final give = _linesOf(_Part.now);
    final keep = _linesOf(_Part.held);
    if (give.isEmpty) {
      _showError(_closing.isEmpty ? 'Nothing to deliver now. Use Book only to keep it all for later.' : 'Nothing to deliver now.');
      return;
    }
    final settings = ref.read(settingsProvider);
    final fixed = _fixedPrice;
    final priced = _priced(_Part.now);
    final total = priced.total + roundOff(priced.total, settings.roundOffEnabled);
    // The payment sheet is the confirmation: it shows what is invoiced.
    final tenders = await showPaymentSheet(
      context,
      title: 'Deliver to ${widget.shop.shopName ?? 'the shop'}',
      summary: 'Invoice ₹${toRupees(total).toStringAsFixed(2)} · ${give.length} item${give.length == 1 ? '' : 's'}'
          '${keep.isEmpty ? '' : '\n${keep.length} item${keep.length == 1 ? '' : 's'} held for the next visit, billed when delivered'}',
      due: toRupees(total),
      action: 'Deliver & print',
    );
    if (tenders == null || !mounted) return;

    final invoices = ref.read(invoiceProvider.notifier);
    final String invoiceNo;
    try {
      invoiceNo = await invoices.takeNextNumber();
    } catch (e) {
      _showError(e is StateError ? e.message : '$e');
      return;
    }
    // The van sale's order carries client_invoice_id as its client_order_id.
    final clientInvoiceId = const Uuid().v4();
    final payments = await _record(tenders, clientInvoiceId);
    if (payments == null) return;
    final orders = ref.read(ordersViewModelProvider.notifier);
    final closing = await orders.heldToClose(_closing);
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    final notes = _notesController.text.trim();
    final date = nowIst().toIso8601String().substring(0, 10);
    final payload = <String, dynamic>{
      'client_invoice_id': clientInvoiceId,
      'invoice_no': invoiceNo,
      'invoice_date': date,
      'sold_at': DateTime.now().toUtc().toIso8601String(),
      'shop_id': widget.shop.shopId,
      'discount_pct': fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      'discount_amount': fixed || _orderDiscountIsPct ? 0 : orderDiscount,
      'price_list_id': _priceListId,
      if (notes.isNotEmpty) 'notes': notes,
      'client_total': toRupees(total),
      if (closing.serverIds.isNotEmpty) 'close_order_ids': closing.serverIds,
      'items': [for (final l in give) _itemJson(l, _Part.now, tax: settings.gstEnabled)],
    };
    await invoices.queueVanSale(QueuedInvoice(
      localId: clientInvoiceId,
      invoiceNo: invoiceNo,
      shopName: widget.shop.shopName,
      invoiceDate: date,
      total: toRupees(total),
      payload: payload,
      status: 'pending',
    ));
    // Held orders still queued here never need sending: this sale delivered them.
    for (final localId in closing.queued) {
      await orders.deleteQueued(localId);
    }
    if (keep.isNotEmpty) {
      await orders.addOrderLineItem(_orderOf(_Part.held,
          notes: [notes, 'Held for next visit · $invoiceNo'].where((s) => s.isNotEmpty).join(' · ')));
    }

    // Printed at the shop from the phone's figures (the server's will match),
    // with any free lines the schemes add (the server adds the same),
    // labelled with their scheme.
    final schemed = _schemed(_Part.now);
    final freeLines = schemed.lines.where((l) => l.free).toList();
    String? schemeName(SchemeLine l) => schemed.applied.where((a) => a.schemeId == l.schemeId).firstOrNull?.name;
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
      payments: payments,
      items: [
        for (var i = 0; i < give.length; i++)
          () {
            final m = give[i].toMoneyLine(fixedPrice: fixed, part: _Part.now);
            return InvoiceItem(
              productName: give[i].variant.product.productName,
              measuringUnit: give[i].variant.unit?.measuringUnit,
              availableUnit: give[i].variant.unit?.availableUnit,
              mrp: give[i].variant.unit?.mrp,
              quantity: m.quantity,
              looseQty: m.looseQty,
              qtyPerBox: give[i].variant.quantityPerBox,
              price: m.price.toDouble(),
              listPrice: give[i].listPrice,
              discountAmount: toRupees(priced.lines[i].lineDiscount + priced.lines[i].orderDiscount),
              taxRate: settings.gstEnabled ? give[i].variant.product.taxRate : null,
              hsnCode: settings.gstEnabled ? give[i].variant.product.hsnCode : null,
              taxableAmount: toRupees(priced.lines[i].taxable),
              taxAmount: toRupees(priced.lines[i].tax),
              totalPrice: toRupees(priced.lines[i].total),
            );
          }(),
        for (final f in freeLines)
          InvoiceItem(
            productName: _variantOf(f)?.product.productName ?? 'Free item',
            schemeName: schemeName(f),
            measuringUnit: _variantOf(f)?.unit?.measuringUnit,
            availableUnit: _variantOf(f)?.unit?.availableUnit,
            quantity: f.quantity,
            looseQty: 0,
            qtyPerBox: f.qtyPerBox,
            price: 0,
            listPrice: _variantOf(f) == null ? null : _listPriceFor(_variantOf(f)!),
            discountAmount: 0,
            taxRate: settings.gstEnabled ? _variantOf(f)?.product.taxRate : null,
            hsnCode: settings.gstEnabled ? _variantOf(f)?.product.hsnCode : null,
            taxableAmount: 0,
            taxAmount: 0,
            totalPrice: 0,
          ),
      ],
    );
    if (mounted) await openInvoicePrint(context, ref, invoice, direct: true, whatsappNo: widget.shop.whatsappNo);
    await _finish(toRupees(total), invoiceNo: invoiceNo);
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
      'price_list_id': _priceListId,
      if (notes.isNotEmpty) 'notes': notes,
      'items': [for (final l in _lines) _itemJson(l, _Part.all)],
    });
  }

  /// Records the payment taken on the sheet for the order [clientOrderId]:
  /// the receipts made (none for credit). Null, saying why, when it can't:
  /// the caller then saves nothing, so the SO can fix it or choose Credit.
  Future<List<Receipt>?> _record(List<Map<String, dynamic>> tenders, String clientOrderId) async {
    if (tenders.isEmpty) return const [];
    if ((widget.shop.shopId ?? 0) == 0) {
      _showError('Sync this shop first to take a payment, or choose Credit.');
      return null;
    }
    try {
      return [
        await recordPayment(ref,
            shopId: widget.shop.shopId!, shopName: widget.shop.shopName, tenders: tenders, clientOrderId: clientOrderId),
      ];
    } catch (e) {
      _showError(e is StateError ? e.message : errorMessage(e));
      return null;
    }
  }

  /// An order of [part] of the lines (all of them, or what is held), priced
  /// here exactly as the server will (core/money.dart); the server still
  /// recomputes and keeps its own figures.
  Order _orderOf(_Part part, {String? notes}) {
    final fixed = _fixedPrice;
    final gst = ref.read(settingsProvider).gstEnabled;
    final lines = _linesOf(part);
    final priced = _priced(part);
    final orderDiscount = double.tryParse(_orderDiscountController.text) ?? 0;
    return Order(
      localOrderId: const Uuid().v4(),
      ownerName: widget.shop.ownerName,
      mobileNo: widget.shop.mobileNo,
      shopNamep: widget.shop.shopName,
      employeeId: ref.read(adminloginViewModelProvider).userId,
      shopId: widget.shop.shopId ?? 0,
      // Added offline, not synced yet: the queue sets shopId once it is.
      shopLocalId: (widget.shop.shopId ?? 0) == 0 ? widget.shop.localId : null,
      orderDate: DateTime.now().toLocal().toIso8601String(),
      items: [
        for (var i = 0; i < lines.length; i++)
          () {
            final m = lines[i].toMoneyLine(fixedPrice: fixed, part: part);
            return OrderItem(
              productName: lines[i].variant.displayLabel,
              productId: lines[i].variant.product.productId!,
              subItemId: lines[i].variant.unit?.subItemId,
              productUnit: lines[i].variant.unit?.label ?? '',
              measuringUnit: lines[i].variant.unit?.measuringUnit,
              price: m.price.toDouble(),
              quantity: m.quantity,
              looseQty: m.looseQty,
              qtyPerBox: lines[i].variant.quantityPerBox,
              discountPct: m.discountPct.toDouble(),
              discountAmount: m.discountAmount.toDouble(),
              discountTotal: toRupees(priced.lines[i].lineDiscount + priced.lines[i].orderDiscount),
              taxRate: gst ? lines[i].variant.product.taxRate : null,
              taxAmount: toRupees(priced.lines[i].tax),
              totalPrice: toRupees(priced.lines[i].total),
            );
          }(),
      ],
      companyId: ref.read(adminloginViewModelProvider).companyId,
      totalPrice: toRupees(priced.total),
      subtotal: toRupees(priced.subtotal),
      discountTotal: toRupees(priced.discount),
      taxAmount: toRupees(priced.tax),
      discountPct: fixed || !_orderDiscountIsPct ? 0 : orderDiscount,
      discountAmount: fixed || _orderDiscountIsPct || part == _Part.held ? 0 : orderDiscount,
      priceListId: _priceListId,
      deliveryDate: _deliveryDate,
      notes: notes == null || notes.isEmpty ? null : notes,
      source: widget.visit == null ? 'phone' : null,
    );
  }

  Future<void> _pickDeliveryDate() async {
    final picked = await pickDeliveryDate(context, _deliveryDate);
    if (picked != null) setState(() => _deliveryDate = picked);
  }

  /// Books the order for delivery later (Book only / Submit order), with
  /// whatever the shop pays now as an advance (the rest is due on delivery).
  /// It needs a delivery date.
  Future<void> _submitOrder() async {
    if (!_linesOk()) return;
    if (_deliveryDate == null) await _pickDeliveryDate();
    if (_deliveryDate == null || !mounted) return;
    var order = _orderOf(_Part.all, notes: _notesController.text.trim());
    final n = order.items.length;
    final date = ValueNotifier(_deliveryDate!);
    final tenders = await showPaymentSheet(
      context,
      title: 'Book order for ${widget.shop.shopName ?? 'the shop'}',
      summary: 'Order ₹${order.totalPrice.toStringAsFixed(2)} · $n item${n == 1 ? '' : 's'}',
      due: order.totalPrice,
      action: 'Book order',
      advance: true,
      deliveryDate: date,
    );
    if (tenders == null || !mounted) return;
    // The date may have been changed on the sheet.
    setState(() => _deliveryDate = date.value);
    order = _orderOf(_Part.all, notes: _notesController.text.trim());
    if (await _record(tenders, order.localOrderId!) == null) return;
    await ref.read(ordersViewModelProvider.notifier).addOrderLineItem(order);
    if (order.deliveryDate != null) await rescheduleDeliveryReminders(ref.read, admin: false);
    await _finish(order.totalPrice);
  }

  /// Closes the visit, says what was saved and goes back to the shops for
  /// the next one.
  Future<void> _finish(double total, {String? invoiceNo}) async {
    final visit = widget.visit;
    // A call has no visit to close.
    if (visit != null) {
      await ref.read(visitViewModelProvider.notifier).addVisit(VisitPayload(
        localId: visit.localId,
        shopId: visit.shopId,
        shopLocalId: visit.shopLocalId,
        employeeId: visit.employeeId,
        lat: visit.lat,
        lng: visit.lng,
        accuracy: visit.accuracy,
        capturedAt: visit.capturedAt,
        punchIn: visit.capturedAt!.toIso8601String(),
        punchOut: DateTime.now().toLocal().toIso8601String(),
      ));
    }
    await ref.read(ordersViewModelProvider.notifier).countTodayOrders();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${invoiceNo == null ? 'Order booked' : 'Invoice $invoiceNo'} · '
          '${widget.shop.shopName ?? ''} · ₹${total.toStringAsFixed(2)}'),
      backgroundColor: _AppColors.green,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.all(16),
    ));
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MainNavigationScreen(initialIndex: 1)),
      (route) => false,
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
    ref.watch(settingsProvider);
    final priceLists = ref.watch(priceListProvider);
    final count = _lines.length;
    return PopScope(
      // Typed counts would be lost: ask first.
      canPop: count == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Leave this sale?'),
            content: Text('The $count item${count == 1 ? '' : 's'} typed here will be lost.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Stay')),
              TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Leave')),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: _AppColors.white,
        appBar: AppBar(
          backgroundColor: _AppColors.white,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: _AppColors.textDark),
            onPressed: () => Navigator.maybePop(context),
          ),
          title: Text(
            '${widget.shop.shopName ?? 'New sale'}${widget.visit == null ? ' · By call' : ''}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _AppColors.textDark, fontSize: 18, fontWeight: FontWeight.w600),
          ),
          actions: [
            // An order by call: ring the shop from here.
            if (widget.visit == null && (widget.shop.mobileNo ?? '').isNotEmpty)
              IconButton(
                tooltip: 'Call the shop',
                icon: const Icon(Icons.call_outlined, color: _AppColors.textDark),
                onPressed: () => launchUrl(Uri(scheme: 'tel', path: widget.shop.mobileNo)),
              ),
            if (showUnfinishedFeatures)
              IconButton(
                tooltip: 'Save as quotation',
                icon: const Icon(Icons.request_quote_outlined, color: _AppColors.textDark),
                onPressed: count == 0 ? null : _saveQuotation,
              ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: [
                    const ButtonSegment(value: true, label: Text('Products')),
                    ButtonSegment(value: false, label: Text('This sale ($count)')),
                  ],
                  selected: {_showProductList},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _showProductList = s.first),
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: _AppColors.orangeLight,
                    selectedForegroundColor: _AppColors.orange,
                  ),
                ),
              ),
            ),
          ),
        ),
        body: state.isLoading
            ? const _Loader()
            : state.productList!.when(
                data: (products) {
                  if (!identical(products, _catalogue)) {
                    _catalogue = products;
                    _allVariants = _buildVariants(products);
                    _filteredVariants = _matching(_searchController.text);
                  }
                  final priced = _priced(_shown);
                  return Column(children: [
                    if (_held.any((o) => o.items.any(_takesOver))) _buildHeldBanner(),
                    if (priceLists.isNotEmpty) _buildPriceLists(priceLists),
                    Expanded(child: _showProductList ? _buildProducts() : _buildSale(priced)),
                    _buildBottomBar(priced),
                  ]);
                },
                loading: () => const _Loader(),
                error: (err, _) => _buildError(err),
              ),
      ),
    );
  }

  // ── Held for this shop ─────────────────────────────────────────────────────

  Widget _buildHeldBanner() {
    final items = [for (final o in _held) for (final i in o.items) if (_takesOver(i)) i];
    return Container(
      width: double.infinity,
      color: _AppColors.orangeLight,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(children: [
        const Icon(Icons.inventory_2_outlined, size: 20, color: _AppColors.orange),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Held for this shop: ${items.map((i) => '${i.productName ?? 'item'} '
                '${piecesLabel(unitsOf(i.quantity, i.looseQty, i.qtyPerBox), i.qtyPerBox)}').join(', ')}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: _AppColors.textDark),
          ),
        ),
        TextButton(onPressed: _addHeld, child: const Text('Add')),
      ]),
    );
  }

  // ── The order's price list (shown also when staff may not edit prices) ────

  Widget _buildPriceLists(List<PriceList> lists) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        children: [
          const Center(child: Text('Price list  ', style: TextStyle(fontSize: 12, color: _AppColors.textGray))),
          for (final (id, name) in [(0, 'Unit price'), for (final l in lists) (l.priceListId ?? 0, l.name)])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(name, style: const TextStyle(fontSize: 12)),
                selected: _priceListId == id,
                onSelected: (_) => _setPriceList(id),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                selectedColor: _AppColors.orangeLight,
                side: BorderSide(color: _priceListId == id ? _AppColors.orange : _AppColors.border),
              ),
            ),
        ],
      ),
    );
  }

  // ── Products: a count box in every row ─────────────────────────────────────

  Widget _buildProducts() {
    // Godown stock, or (godown off) a loaded van's; untracked units have no figure.
    final showStock = ref.watch(settingsProvider).inventoryEnabled || ref.watch(settingsProvider).vanSalesEnabled;
    return Column(
      children: [
        Container(
          color: _AppColors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: _buildSearchBar(),
        ),
        const Divider(height: 1, color: _AppColors.border),
        Expanded(
          child: _filteredVariants.isEmpty
              ? const Center(
                  child: Text('No products found', style: TextStyle(color: _AppColors.textGray, fontSize: 14)),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _filteredVariants.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: _AppColors.border),
                  itemBuilder: (_, i) {
                    final v = _filteredVariants[i];
                    final item = _orderItems[v.uniqueKey];
                    return _ProductSelectRow(
                      key: ValueKey(v.uniqueKey),
                      variant: v,
                      price: item != null && item.price > 0 ? item.price : _listPriceFor(v),
                      count: _countFor(v),
                      onChanged: () => _countChanged(v),
                      showStock: showStock,
                    );
                  },
                ),
        ),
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

  // ── This sale: pieces, price, discount, what is given now ──────────────────

  Widget _buildSale(PricedOrder priced) {
    // Every line made so far, also while its count is cleared to retype it.
    final items = _orderItems.entries.toList();
    final shown = _linesOf(_shown);
    final fixed = _fixedPrice;
    final van = _vanSales;
    if (items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('Type a count next to a product to add it.',
              textAlign: TextAlign.center, style: TextStyle(color: _AppColors.textGray, fontSize: 14)),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              fixed ? 'Prices come from the price list.' : 'Change the price, pieces or discount if needed.',
              if (van) 'Give now: leave blank to give it all; the rest is held for the next visit.',
            ].join(' '),
            style: const TextStyle(fontSize: 13, color: _AppColors.textGray),
          ),
          const SizedBox(height: 12),
          for (final e in items)
            () {
              final i = shown.indexOf(e.value);
              return _EditableOrderRow(
                item: e.value,
                lineTotal: i < 0 ? 0 : toRupees(priced.lines[i].total),
                lineTax: i < 0 ? 0 : toRupees(priced.lines[i].tax),
                fixedPrice: fixed,
                showGive: van,
                onRemove: () => _removeItem(e.key),
                onChanged: () => setState(() {}),
              );
            }(),
          // An extra item given free on this sale (billed as "Free", price 0).
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _pickFreeItem,
              style: TextButton.styleFrom(foregroundColor: _AppColors.orange),
              icon: const Icon(Icons.card_giftcard_outlined, size: 18),
              label: const Text('Add free item'),
            ),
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
          // A future order: the day to deliver (a 9 am reminder that day).
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.event_outlined, color: _AppColors.orange),
            title: Text(_deliveryDate == null ? 'Delivery date' : 'Deliver on ${deliveryDateLabel(_deliveryDate!)}',
                style: const TextStyle(fontSize: 13, color: _AppColors.textDark)),
            trailing: _deliveryDate == null
                ? const Icon(Icons.chevron_right, color: _AppColors.iconGray)
                : IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: 'No delivery date',
                    onPressed: () => setState(() => _deliveryDate = null),
                  ),
            onTap: _pickDeliveryDate,
          ),
          _buildSummary(priced),
        ],
      ),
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
    Widget row(String label, String value, {bool bold = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: color ?? (bold ? _AppColors.textDark : _AppColors.textGray)))),
            Text(value, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color ?? _AppColors.textDark)),
          ]),
        );
    String money(int paise) => '₹${toRupees(paise).toStringAsFixed(2)}';
    final settings = ref.watch(settingsProvider);
    final van = _vanSales;
    final s = _schemed(_shown);
    final ro = van ? roundOff(p.total, settings.roundOffEnabled) : 0;
    final held = van ? _linesOf(_Part.held) : const <_TempOrderItem>[];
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
        for (final a in s.applied)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              const Icon(Icons.local_offer_outlined, size: 14, color: _AppColors.orange),
              const SizedBox(width: 6),
              Expanded(child: Text(a.name, style: const TextStyle(fontSize: 12, color: _AppColors.orange, fontWeight: FontWeight.w600))),
            ]),
          ),
        for (final f in s.lines.where((l) => l.free))
          row('Free: ${_variantOf(f)?.displayLabel ?? 'item'}', f.qtyPerBox == null ? '× ${f.quantity}' : '× ${f.quantity} box'),
        if (p.tax > 0) row('GST', money(p.tax)),
        if (ro != 0) row('Round off', money(ro)),
        const Divider(height: 12, color: _AppColors.border),
        row(van ? 'Invoice now' : 'Total', money(p.total + ro), bold: true),
        if (held.isNotEmpty)
          row('Held for the next visit (${held.length})', money(_priced(_Part.held).total), color: _AppColors.orange),
        // Stock on (godown or van): lines asking for more than the (cached) stock. A warning only.
        if (settings.inventoryEnabled || settings.vanSalesEnabled)
          for (final i in _linesOf(_shown))
            if (i.variant.unit?.stockQty != null &&
                () {
                  final m = i.toMoneyLine(fixedPrice: false, part: _shown);
                  return unitsOf(m.quantity, m.looseQty, i.variant.quantityPerBox) > i.variant.unit!.stockQty!;
                }())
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

  // ── Bottom bar (both views; stays above the keyboard) ──────────────────────

  Widget _buildBottomBar(PricedOrder priced) {
    final van = _vanSales;
    final count = _lines.length;
    final empty = count == 0;
    var boxes = 0, pieces = 0;
    for (final i in _linesOf(_shown)) {
      final m = i.toMoneyLine(fixedPrice: false, part: _shown);
      boxes += m.quantity;
      pieces += m.looseQty;
    }
    final total = van ? priced.total + roundOff(priced.total, ref.read(settingsProvider).roundOffEnabled) : priced.total;
    final held = van ? _linesOf(_Part.held) : const <_TempOrderItem>[];
    const buttonText = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: _AppColors.white,
        border: Border(top: BorderSide(color: _AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$count item${count == 1 ? '' : 's'} · Qty $boxes${pieces > 0 ? ' + $pieces pcs' : ''}',
                      style: const TextStyle(fontSize: 12, color: _AppColors.textGray)),
                  Text(
                    '₹${toRupees(total).toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: _AppColors.textDark),
                  ),
                  if (held.isNotEmpty)
                    Text('+ ₹${toRupees(_priced(_Part.held).total).toStringAsFixed(2)} held',
                        style: const TextStyle(fontSize: 11, color: _AppColors.orange, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // Held items added from the banner are booked already: no Book only.
            if (van && _closing.isEmpty) ...[
              OutlinedButton(
                onPressed: empty ? null : () => once(_submitOrder),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _AppColors.orange,
                  side: const BorderSide(color: _AppColors.orange),
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  shape: shape,
                  textStyle: buttonText,
                ),
                child: const Text('Book only'),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: ElevatedButton(
                onPressed: empty ? null : () => once(van ? _deliver : _submitOrder),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _AppColors.orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: shape,
                  elevation: 0,
                  textStyle: buttonText,
                ),
                child: Text(van ? 'Deliver' : 'Submit order'),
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
    _searchController.dispose();
    _orderDiscountController.dispose();
    _notesController.dispose();
    for (final item in _orderItems.values) {
      item.dispose();
    }
    for (final c in _counts.values) {
      c.dispose();
    }
    super.dispose();
  }
}

// ── Product row: its count box from the start ─────────────────────────────────

/// A product with its count box: the shop says "Colgate 5", the SO types 5
/// in Colgate's row. Highlighted while it has a count.
class _ProductSelectRow extends StatelessWidget {
  final _ProductVariant variant;
  /// Shown only; changed in This sale.
  final double? price;
  final TextEditingController count;
  final VoidCallback onChanged;
  /// Stock is on: show what the catalogue copy says is in stock.
  final bool showStock;

  const _ProductSelectRow({
    super.key,
    required this.variant,
    required this.price,
    required this.count,
    required this.onChanged,
    this.showStock = false,
  });

  @override
  Widget build(BuildContext context) {
    final qpb = variant.quantityPerBox;
    final inSale = (int.tryParse(count.text) ?? 0) > 0;
    final details = [
      if (price != null) '₹${price!.toStringAsFixed(2)}${qpb != null ? '/box' : ''}',
      if (qpb != null) '$qpb per box',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: inSale ? _AppColors.orangeLight : _AppColors.white,
      child: Row(
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                variant.displayLabel,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: inSale ? FontWeight.w600 : FontWeight.w400,
                    color: _AppColors.textDark),
              ),
              if (details.isNotEmpty)
                Text(details, style: const TextStyle(fontSize: 12, color: _AppColors.textGray)),
              if (showStock && variant.unit?.stockQty != null)
                Text(
                  'In stock: ${piecesLabel(variant.unit!.stockQty!, qpb)}',
                  style: TextStyle(
                      fontSize: 12,
                      color: variant.unit!.stockQty! <= 0 ? _AppColors.red : _AppColors.textGray),
                ),
            ]),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 64,
            child: _CompactInputField(
              controller: count,
              hint: '0',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              onChanged: (_) => onChanged(),
            ),
          ),
          SizedBox(
            width: 32,
            child: Text(qpb != null ? ' box' : ' pcs', style: const TextStyle(fontSize: 12, color: _AppColors.textGray)),
          ),
        ],
      ),
    );
  }
}

// ── Editable Order Row (This sale) ────────────────────────────────────────────

/// One line: price (read-only when staff may not edit prices), the count asked
/// (shared with the product's row), loose pieces (when the unit has a box
/// size), the line's discount and, on a van sale, what is given now.
/// [lineTotal] and [lineTax] come from core/money.dart.
class _EditableOrderRow extends StatelessWidget {
  final _TempOrderItem item;
  final double lineTotal;
  final double lineTax;
  final bool fixedPrice;
  /// A van sale: what is given now, the rest held for the next visit.
  final bool showGive;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  const _EditableOrderRow({
    required this.item,
    required this.lineTotal,
    required this.lineTax,
    required this.fixedPrice,
    required this.showGive,
    required this.onRemove,
    required this.onChanged,
  });

  static final _decimal = [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))];
  static final _digits = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)];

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
    final priceLocked = item.free || (fixedPrice && item.listPrice != null);
    final held = item.held;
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
                    child: item.free
                        ? const Text('FREE', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _AppColors.green))
                        : Text('₹${item.listPrice!.toStringAsFixed(2)}',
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
            showGive ? (qpb != null ? 'Asked: boxes' : 'Asked') : (qpb != null ? 'Boxes' : 'Qty'),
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
        if (showGive) ...[
          const SizedBox(height: 8),
          Row(children: [
            const Expanded(
              child: Text('Give now', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _AppColors.textDark)),
            ),
            const SizedBox(width: 8),
            _field(
              qpb != null ? 'Boxes' : 'Qty',
              _CompactInputField(
                controller: item.giveController,
                hint: '${item.quantity}',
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
                  controller: item.giveLooseController,
                  hint: '${item.looseQty}',
                  keyboardType: TextInputType.number,
                  inputFormatters: _digits,
                  onChanged: (_) => onChanged(),
                ),
              ),
            ],
          ]),
          if (held == null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('More than was asked', style: TextStyle(fontSize: 12, color: _AppColors.red, fontWeight: FontWeight.w600)),
              ),
            )
          else if (held.quantity > 0 || held.loose > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${piecesLabel(unitsOf(held.quantity, held.loose, qpb), qpb)} held for the next visit',
                  style: const TextStyle(fontSize: 12, color: _AppColors.orange, fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
        if (!fixedPrice && !item.free) ...[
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
      // A tap selects the value, so typing replaces it (no backspacing).
      onTap: () => controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length),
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
