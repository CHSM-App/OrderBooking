import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/money.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:uuid/uuid.dart';

// ── Brand tokens ──────────────────────────────────────────────────────────────
const _kPrimary       = Color(0xFFE8720C);
const _kSurface       = Color(0xFFFFFFFF);
const _kBackground    = Color(0xFFF5F5F5);
const _kTextPrimary   = Color(0xFF1A1A1A);
const _kTextSecondary = Color(0xFF6B6B6B);
const _kDivider       = Color(0xFFEEEEEE);
const _kGreen         = Color(0xFF16A34A);
const _kRed           = Color(0xFFDC2626);

const _kMeasuringUnits = ['g', 'kg', 'ml', 'L', 'pcs', 'pack', 'dozen'];

/// One pack size being edited. [subItemId] null = new.
class _UnitDraft {
  final int? subItemId;
  String measuringUnit;
  final size = TextEditingController();
  final price = TextEditingController();
  final perBox = TextEditingController();
  final mrp = TextEditingController();
  final barcode = TextEditingController();
  final lowStock = TextEditingController();

  _UnitDraft({this.subItemId, this.measuringUnit = 'pcs'});

  factory _UnitDraft.from(ProductSubType u) {
    String n(num? v) => v == null ? '' : (v % 1 == 0 ? v.toInt().toString() : v.toString());
    return _UnitDraft(subItemId: u.subItemId, measuringUnit: u.measuringUnit ?? 'pcs')
      ..size.text = n(u.availableUnit)
      ..price.text = n(u.price)
      ..perBox.text = n(u.quantityPerBox)
      ..mrp.text = n(u.mrp)
      ..barcode.text = u.barcode ?? ''
      ..lowStock.text = n(u.lowStockThreshold);
  }

  ProductSubType toUnit() => ProductSubType(
        subItemId: subItemId,
        measuringUnit: measuringUnit,
        availableUnit: double.parse(size.text.trim()),
        price: double.tryParse(price.text.trim()),
        quantityPerBox: int.tryParse(perBox.text.trim()),
        mrp: double.tryParse(mrp.text.trim()),
        barcode: barcode.text.trim().isEmpty ? null : barcode.text.trim(),
        lowStockThreshold: double.tryParse(lowStock.text.trim()),
      );

  void dispose() {
    for (final c in [size, price, perBox, mrp, barcode, lowStock]) {
      c.dispose();
    }
  }
}

/// Add or edit a product: name, default box size, tax (when GST is on) and
/// its units (pack sizes), each with a price. Saving sends every unit: one
/// with an id is updated, a new one is added. Removed units are deleted after
/// the save.
class AddProductPage extends ConsumerStatefulWidget {
  final int adminId;
  final Product? initialProduct;

  const AddProductPage({super.key, required this.adminId, this.initialProduct});

  @override
  ConsumerState<AddProductPage> createState() => _AddProductPageState();
}

class _AddProductPageState extends ConsumerState<AddProductPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  final _hsnCtrl = TextEditingController();
  double? _taxRate;
  bool _inclusive = false;
  final List<_UnitDraft> _units = [];
  final List<int> _removedUnitIds = [];
  bool _saving = false;

  bool get _isEdit => widget.initialProduct != null;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProduct;
    if (p != null) {
      _nameCtrl.text = p.productName ?? '';
      _qtyCtrl.text = p.quantityPerBox?.toString() ?? '';
      _hsnCtrl.text = p.hsnCode ?? '';
      _taxRate = p.taxRate;
      _inclusive = p.priceInclusiveTax;
      _units.addAll(p.subtypes.map(_UnitDraft.from));
    }
    if (_units.isEmpty) _units.add(_UnitDraft());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _qtyCtrl.dispose();
    _hsnCtrl.dispose();
    for (final u in _units) {
      u.dispose();
    }
    super.dispose();
  }

  void _snack(String msg, {Color color = _kPrimary, IconData icon = Icons.info_outline_rounded}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        Icon(icon, color: Colors.white, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
      ]),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<bool> _ensureOnline() async {
    final ok = await ref.read(networkServiceProvider).checkConnection();
    if (!ok) ref.invalidate(networkStatusProvider);
    return ok;
  }

  String _capitalizeFirst(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return trimmed;
    return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
  }

  void _removeUnit(int i) {
    final u = _units[i];
    // The server deactivates a product left without units; don't let that
    // happen by surprise.
    final savedLeft = _units.where((x) => x.subItemId != null).length;
    if (u.subItemId != null && savedLeft == 1) {
      _snack('A product needs at least one unit. Add the new one before removing this.', color: _kRed);
      return;
    }
    setState(() {
      if (u.subItemId != null) _removedUnitIds.add(u.subItemId!);
      _units.removeAt(i).dispose();
    });
  }

  Future<void> _submit() async {
    if (!await _ensureOnline()) {
      _snack('No internet connection', color: Colors.grey.shade800, icon: Icons.wifi_off_rounded);
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    final product = Product(
      productId: widget.initialProduct?.productId,
      productName: _capitalizeFirst(_nameCtrl.text),
      createdBy: ref.read(adminloginViewModelProvider).userId,
      companyId: ref.read(adminloginViewModelProvider).companyId ?? '',
      quantityPerBox: int.tryParse(_qtyCtrl.text.trim()),
      localId: widget.initialProduct?.localId ?? const Uuid().v4(),
      hsnCode: _hsnCtrl.text.trim().isEmpty ? null : _hsnCtrl.text.trim(),
      taxRate: _taxRate,
      priceInclusiveTax: _inclusive,
      subtypes: [for (final u in _units) u.toUnit()],
    );

    final productVM = ref.read(productViewModelProvider.notifier);
    setState(() => _saving = true);
    try {
      await productVM.addOrUpdateProduct(product);
      if (_removedUnitIds.isNotEmpty) await productVM.deleteProductSubType(_removedUnitIds);
      productVM.fetchProductList(ref.read(adminloginViewModelProvider).companyId ?? '');
      _snack(_isEdit ? 'Product updated successfully' : 'Product added successfully',
          color: _kGreen, icon: Icons.check_circle_outline_rounded);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _snack('Failed to save product: ${errorMessage(e)}', color: _kRed, icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _inputDec({required String hint, IconData? icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 14, color: _kTextSecondary, fontWeight: FontWeight.w400),
      prefixIcon: icon == null ? null : Icon(icon, size: 20, color: _kTextSecondary),
      filled: true,
      fillColor: _kBackground,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _kDivider)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _kDivider)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _kPrimary, width: 1.5)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _kRed)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _kRed, width: 1.5)),
    );
  }

  Widget _label(String text, IconData icon) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Icon(icon, size: 14, color: _kTextSecondary),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _kTextSecondary)),
        ]),
      );

  Widget _card(String title, IconData icon, List<Widget> children, {Widget? action}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: _kPrimary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(9)),
                child: Icon(icon, size: 17, color: _kPrimary),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kTextPrimary))),
              ?action,
            ]),
          ),
          const Divider(height: 1, color: _kDivider),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
          ),
        ],
      ),
    );
  }

  static final _decimal = [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))];
  static final _digits = [FilteringTextInputFormatter.digitsOnly];

  Widget _unitRow(int i) {
    final u = _units[i];
    final units = {..._kMeasuringUnits, u.measuringUnit}.toList();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _kBackground, borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        Row(children: [
          Expanded(
            flex: 3,
            child: TextFormField(
              controller: u.size,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimal,
              decoration: _inputDec(hint: 'Size (e.g. 250)'),
              validator: (v) => (double.tryParse(v?.trim() ?? '') ?? 0) > 0 ? null : 'Enter the size',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: DropdownButtonFormField<String>(
              initialValue: u.measuringUnit,
              decoration: _inputDec(hint: 'Unit'),
              items: [for (final m in units) DropdownMenuItem(value: m, child: Text(m))],
              onChanged: (v) => setState(() => u.measuringUnit = v ?? u.measuringUnit),
            ),
          ),
          IconButton(
            tooltip: 'Remove unit',
            icon: const Icon(Icons.delete_outline_rounded, color: _kRed),
            onPressed: _units.length == 1 ? null : () => _removeUnit(i),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextFormField(
              controller: u.price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimal,
              decoration: _inputDec(hint: 'Price ₹ (per box)'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              controller: u.perBox,
              keyboardType: TextInputType.number,
              inputFormatters: _digits,
              decoration: _inputDec(hint: 'Pieces / box'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextFormField(
              controller: u.mrp,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimal,
              decoration: _inputDec(hint: 'MRP ₹ (optional)'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              controller: u.barcode,
              decoration: _inputDec(hint: 'Barcode (optional)'),
            ),
          ),
        ]),
        if (ref.watch(settingsProvider).inventoryEnabled) ...[
          const SizedBox(height: 8),
          TextFormField(
            controller: u.lowStock,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: _inputDec(hint: 'Low-stock alert at (pieces, optional)'),
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gst = ref.watch(settingsProvider).gstEnabled;
    return Scaffold(
      backgroundColor: _kBackground,
      appBar: AppBar(
        backgroundColor: _kSurface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: _kTextPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          _isEdit ? 'Edit Product' : 'Add Product',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _kTextPrimary),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: _kDivider),
        ),
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _card('Product Information', Icons.inventory_2_outlined, [
                _label('Product Name', Icons.shopping_bag_outlined),
                TextFormField(
                  controller: _nameCtrl,
                  style: const TextStyle(fontSize: 14, color: _kTextPrimary),
                  decoration: _inputDec(hint: 'Enter product name', icon: Icons.shopping_bag_outlined),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter product name' : null,
                ),
                const SizedBox(height: 18),
                _label('Pieces per Box (used when a unit has none)', Icons.inventory_2_outlined),
                TextFormField(
                  controller: _qtyCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: _digits,
                  style: const TextStyle(fontSize: 14, color: _kTextPrimary),
                  decoration: _inputDec(hint: 'e.g. 12', icon: Icons.inventory_2_outlined),
                ),
              ]),

              if (gst)
                _card('Tax (GST)', Icons.receipt_long_outlined, [
                  _label('HSN code', Icons.qr_code_2_outlined),
                  TextFormField(
                    controller: _hsnCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [..._digits, LengthLimitingTextInputFormatter(8)],
                    decoration: _inputDec(hint: '4, 6 or 8 digits', icon: Icons.qr_code_2_outlined),
                    validator: (v) {
                      final t = v?.trim() ?? '';
                      return t.isEmpty || [4, 6, 8].contains(t.length) ? null : 'HSN code must be 4, 6 or 8 digits';
                    },
                  ),
                  const SizedBox(height: 14),
                  _label('GST rate', Icons.percent_rounded),
                  DropdownButtonFormField<double?>(
                    initialValue: _taxRate,
                    decoration: _inputDec(hint: 'No GST rate', icon: Icons.percent_rounded),
                    items: [
                      const DropdownMenuItem<double?>(value: null, child: Text('Not set (untaxed)')),
                      for (final r in gstRates) DropdownMenuItem<double?>(value: r.toDouble(), child: Text('$r%')),
                    ],
                    onChanged: (v) => setState(() => _taxRate = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: _kPrimary,
                    title: const Text('Prices include GST', style: TextStyle(fontSize: 14)),
                    subtitle: const Text('Off: GST is added on top of the price', style: TextStyle(fontSize: 12)),
                    value: _inclusive,
                    onChanged: (v) => setState(() => _inclusive = v),
                  ),
                ]),

              _card(
                'Units (pack sizes)',
                Icons.straighten_rounded,
                [for (var i = 0; i < _units.length; i++) _unitRow(i)],
                action: TextButton.icon(
                  onPressed: () => setState(() => _units.add(_UnitDraft())),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add unit'),
                  style: TextButton.styleFrom(foregroundColor: _kPrimary),
                ),
              ),

              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : _submit,
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
                  label: Text(
                    _saving ? 'Saving…' : (_isEdit ? 'Update Product' : 'Submit Product'),
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kPrimary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),

              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}
