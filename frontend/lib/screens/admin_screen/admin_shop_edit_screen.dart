import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/text.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';

const _kOrange = Color(0xFFE8720C);

/// Edit of a shop's details and billing fields (PUT api/shops/:id). Type,
/// location and photo are not edited here. Field staff ([admin] false) edit
/// the details only: pricing and credit stay the admin's. Pops true when saved.
class AdminShopEditScreen extends ConsumerStatefulWidget {
  final ShopDetails shop;
  final bool admin;
  const AdminShopEditScreen({super.key, required this.shop, this.admin = true});

  @override
  ConsumerState<AdminShopEditScreen> createState() => _AdminShopEditScreenState();
}

class _AdminShopEditScreenState extends ConsumerState<AdminShopEditScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.shop.shopName);
  late final _owner = TextEditingController(text: widget.shop.ownerName);
  late final _address = TextEditingController(text: widget.shop.address);
  late final _mobile = TextEditingController(text: widget.shop.mobileNo);
  late final _email = TextEditingController(text: widget.shop.email);
  late final _pincode = TextEditingController(text: widget.shop.pincode);
  late final _gstin = TextEditingController(text: widget.shop.gstin);
  late final _whatsapp = TextEditingController(text: widget.shop.whatsappNo);
  late final _fssai = TextEditingController(text: widget.shop.fssaiNo);
  late final _licence = TextEditingController(text: widget.shop.licenceNo);
  late final _limit = TextEditingController(text: _num(widget.shop.creditLimit));
  late final _opening = TextEditingController(text: _num(widget.shop.openingBalance));
  late String? _openingDate = widget.shop.openingBalanceDate?.substring(0, 10);
  late int? _priceListId = widget.shop.priceListId;
  late int? _distributorId = widget.shop.distributorId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.admin) Future.microtask(() => ref.read(priceListProvider.notifier).load());
  }

  static String _num(double? v) => v == null || v == 0 ? '' : v.toStringAsFixed(v % 1 == 0 ? 0 : 2);
  static String? _blankToNull(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  @override
  void dispose() {
    for (final c in [_name, _owner, _address, _mobile, _email, _pincode, _gstin, _whatsapp, _fssai, _licence, _limit, _opening]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_openingDate ?? '') ?? now,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _openingDate =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = widget.shop;
    final updated = ShopDetails(
      // Kept for a shop still waiting to sync: it goes up as edited.
      localId: s.localId,
      createdBy: s.createdBy,
      latitude: s.latitude,
      longitude: s.longitude,
      shopSelfie: s.shopSelfie,
      isSynced: s.isSynced,
      syncAction: s.syncAction,
      shopId: s.shopId,
      companyId: s.companyId,
      regionId: s.regionId,
      type: s.type,
      shopName: titleCase(_name.text),
      ownerName: _blankToNull(_owner) == null ? null : titleCase(_owner.text),
      address: _blankToNull(_address),
      mobileNo: _blankToNull(_mobile),
      email: _blankToNull(_email),
      pincode: _blankToNull(_pincode),
      gstin: _blankToNull(_gstin)?.toUpperCase(),
      whatsappNo: _blankToNull(_whatsapp),
      fssaiNo: _blankToNull(_fssai),
      licenceNo: _blankToNull(_licence),
      creditLimit: double.tryParse(_limit.text.trim()),
      openingBalance: double.tryParse(_opening.text.trim()) ?? 0,
      openingBalanceDate: _openingDate,
      priceListId: _priceListId,
      distributorId: _distributorId,
    );
    setState(() => _saving = true);
    try {
      await ref.read(shopViewModelProvider.notifier)
          .updateShop(updated, ref.read(adminloginViewModelProvider).companyId ?? '', admin: widget.admin);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Shop updated'), backgroundColor: Colors.green));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gst = ref.watch(settingsProvider).gstEnabled;
    final lists = ref.watch(priceListProvider);
    final money = [FilteringTextInputFormatter.allow(RegExp(r'^-?\d*\.?\d{0,2}'))];

    return Scaffold(
      appBar: AppBar(title: const Text('Edit shop'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _field(_name, 'Shop name', max: 50, words: true, check: (v) => v.isEmpty ? 'Shop name is required' : null),
            _field(_owner, 'Owner name', max: 50, words: true),
            _field(_address, 'Address', max: 250, lines: 2),
            _field(_mobile, 'Calling number', keyboard: TextInputType.phone,
                check: (v) => v.isEmpty || RegExp(r'^[6-9]\d{9}$').hasMatch(v) ? null : '10-digit mobile number'),
            _field(_whatsapp, 'WhatsApp number', keyboard: TextInputType.phone,
                check: (v) => v.isEmpty || RegExp(r'^[6-9]\d{9}$').hasMatch(v) ? null : '10-digit mobile number'),
            _field(_email, 'Email', keyboard: TextInputType.emailAddress),
            _field(_pincode, 'Pincode', max: 6, keyboard: TextInputType.number,
                check: (v) => v.isEmpty || RegExp(r'^\d{6}$').hasMatch(v) ? null : '6 digits'),
            // Kept as it is (not cleared) when GST is off and the field is hidden.
            if (gst)
              _field(_gstin, 'GSTIN', max: 15, caps: true,
                  check: (v) => v.isEmpty || gstinValid(v.toUpperCase()) ? null : 'Invalid GSTIN. Check the 15 characters.'),
            _field(_fssai, 'FSSAI number', max: 14, keyboard: TextInputType.number,
                check: (v) => v.isEmpty || RegExp(r'^\d{14}$').hasMatch(v) ? null : '14 digits'),
            _field(_licence, 'Licence number', max: 50),
            // Pricing and credit are the admin's.
            if (widget.admin) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 8, 4, 12),
                child: Text('Pricing', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<int?>(
                  // A list deleted meanwhile is not offered; fall back to none.
                  initialValue: lists.any((l) => l.priceListId == _priceListId) ? _priceListId : null,
                  decoration: const InputDecoration(labelText: 'Price list', border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('None (unit prices)')),
                    for (final l in lists) DropdownMenuItem<int?>(value: l.priceListId, child: Text(l.name)),
                  ],
                  onChanged: (v) => setState(() => _priceListId = v),
                ),
              ),
              // Shops only: the distributor that supplies it (Phase 9 report).
              if ((widget.shop.type ?? 1) == 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Builder(builder: (_) {
                    final distributors = (ref.watch(shopViewModelProvider).shopList?.value ?? const <ShopDetails>[])
                        .where((s) => s.type == 2 && (s.shopId ?? 0) > 0 && s.isDeleted != true)
                        .toList();
                    return DropdownButtonFormField<int?>(
                      initialValue: distributors.any((d) => d.shopId == _distributorId) ? _distributorId : null,
                      decoration: const InputDecoration(labelText: 'Supplied by distributor', border: OutlineInputBorder()),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('None')),
                        for (final d in distributors) DropdownMenuItem<int?>(value: d.shopId, child: Text(d.shopName ?? '')),
                      ],
                      onChanged: (v) => setState(() => _distributorId = v),
                    );
                  }),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 8, 4, 12),
                child: Text('Credit', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              _field(_limit, 'Credit limit (₹, empty = no limit)', keyboard: const TextInputType.numberWithOptions(decimal: true),
                  formatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))]),
              _field(_opening, 'Opening balance (₹ the shop already owed)',
                  keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true), formatters: money),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Opening balance as of'),
                subtitle: Text(_openingDate ?? 'Not set'),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: _pickDate,
              ),
            ],
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kOrange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label,
      {int? max, int lines = 1, bool caps = false, bool words = false, TextInputType? keyboard,
      List<TextInputFormatter>? formatters, String? Function(String)? check}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: c,
        maxLength: max,
        maxLines: lines,
        keyboardType: keyboard,
        inputFormatters: formatters,
        textCapitalization: caps ? TextCapitalization.characters : words ? TextCapitalization.words : TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
        validator: (v) => check?.call(v?.trim() ?? ''),
      ),
    );
  }
}
