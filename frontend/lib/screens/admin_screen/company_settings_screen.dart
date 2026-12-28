import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/printer_settings_screen.dart';

const _kOrange = Color(0xFFFF8C42);

/// Company profile, feature switches and print settings (GET/PUT api/settings).
/// Everyone can open it; only the company owner can change it (the server
/// enforces the same, and the switch dependencies).
class CompanySettingsScreen extends ConsumerStatefulWidget {
  const CompanySettingsScreen({super.key});

  @override
  ConsumerState<CompanySettingsScreen> createState() => _CompanySettingsScreenState();
}

class _CompanySettingsScreenState extends ConsumerState<CompanySettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _c = {
    for (final k in const ['name', 'address', 'phone', 'email', 'fssai', 'gstin', 'prefix', 'upi', 'terms',
      'acName', 'acNo', 'bank', 'branch', 'ifsc', 'approval'])
      k: TextEditingController(),
  };
  late bool _gst, _invoicing, _van, _inventory, _batches, _roundOff, _staffPrice, _portal;
  late String _paper;
  late bool _showLogo, _showBank, _showUpiQr, _showHsn, _showMrp, _showSignature, _showTerms;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _fill(ref.read(settingsProvider));
    // Start from the server's copy, not a stale device one.
    Future.microtask(() async {
      await ref.read(settingsProvider.notifier).load(ref.read(adminloginViewModelProvider).companyId ?? '');
      if (mounted) setState(() => _fill(ref.read(settingsProvider)));
    });
  }

  void _fill(CompanySettings s) {
    final p = s.printSettings;
    final values = {
      'name': s.companyName, 'address': s.address, 'phone': s.phone, 'email': s.email, 'fssai': s.fssaiNo,
      'gstin': s.gstinNo, 'prefix': s.invoicePrefix, 'upi': s.upiId, 'terms': p.termsText,
      'acName': p.bank.accountName, 'acNo': p.bank.accountNo, 'bank': p.bank.bankName,
      'branch': p.bank.branch, 'ifsc': p.bank.ifsc,
      'approval': s.approvalOverAmount?.toStringAsFixed(0),
    };
    values.forEach((k, v) => _c[k]!.text = v ?? '');
    _gst = s.gstEnabled;
    _invoicing = s.invoicingEnabled;
    _van = s.vanSalesEnabled;
    _inventory = s.inventoryEnabled;
    _batches = s.batchTrackingEnabled;
    _roundOff = s.roundOffEnabled;
    _staffPrice = s.staffCanEditPrice;
    _portal = s.portalEnabled;
    _paper = p.defaultPaper;
    _showLogo = p.showLogo;
    _showBank = p.showBank;
    _showUpiQr = p.showUpiQr;
    _showHsn = p.showHsnSummary;
    _showMrp = p.showMrp;
    _showSignature = p.showSignature;
    _showTerms = p.showTerms;
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _t(String k) => _c[k]!.text.trim();

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final current = ref.read(settingsProvider);
    final next = CompanySettings(
      companyId: current.companyId,
      companyName: _t('name'),
      address: _t('address'),
      gstinNo: _t('gstin').toUpperCase(),
      phone: _t('phone'),
      email: _t('email'),
      fssaiNo: _t('fssai'),
      upiId: _t('upi'),
      invoicePrefix: _t('prefix').toUpperCase(),
      taRatePerKm: current.taRatePerKm,
      approvalOverAmount: double.tryParse(_t('approval')),
      gstEnabled: _gst,
      invoicingEnabled: _invoicing,
      vanSalesEnabled: _invoicing && _van,
      inventoryEnabled: _inventory,
      batchTrackingEnabled: _inventory && _batches,
      roundOffEnabled: _roundOff,
      staffCanEditPrice: _staffPrice,
      portalEnabled: _portal,
      printSettings: PrintSettings(
        defaultPaper: _paper,
        showLogo: _showLogo,
        showBank: _showBank,
        showUpiQr: _showUpiQr,
        showHsnSummary: _showHsn,
        showMrp: _showMrp,
        showSignature: _showSignature,
        showTerms: _showTerms,
        termsText: _t('terms'),
        bank: BankDetails(
          accountName: _t('acName'), accountNo: _t('acNo'), bankName: _t('bank'), branch: _t('branch'), ifsc: _t('ifsc').toUpperCase(),
        ),
      ),
    );
    setState(() => _saving = true);
    try {
      await ref.read(settingsProvider.notifier).save(next);
      if (!mounted) return;
      setState(() => _fill(ref.read(settingsProvider)));
      _snack('Settings saved', Colors.green);
    } catch (e) {
      _snack(errorMessage(e), Colors.red);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickLogo() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (picked == null) return;
    try {
      await ref.read(settingsProvider.notifier).uploadLogo(File(picked.path));
      _snack('Logo updated', Colors.green);
    } catch (e) {
      _snack(errorMessage(e), Colors.red);
    }
  }

  void _snack(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(adminloginViewModelProvider).isSuperadmin ?? false;
    final s = ref.watch(settingsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Company settings'),
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        actions: [
          if (owner)
            TextButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: !owner,
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              if (!owner)
                const _Note('Only the company owner can change these settings.'),

              // Set by RetailPulse support (superadmin); read-only here.
              _Section('Plan', [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${(s.plan ?? 'standard')[0].toUpperCase()}${(s.plan ?? 'standard').substring(1)} plan'),
                  subtitle: Text([
                    s.maxFieldStaff == null ? 'Any number of field staff' : 'Up to ${s.maxFieldStaff} field staff',
                    if (s.trialEndsAt != null) 'Trial ends ${s.trialEndsAt!.substring(0, 10)}',
                    if (!s.allowVanSales) 'Van sales not included',
                  ].join(' · ')),
                ),
              ]),

              _Section('Business', [
                _logoRow(s),
                _field('name', 'Company name', max: 100, required: true),
                _field('address', 'Address', max: 250, lines: 2),
                _field('phone', 'Phone', keyboard: TextInputType.phone,
                    validator: (v) => v!.isEmpty || RegExp(r'^[0-9 +-]{6,15}$').hasMatch(v) ? null : '6–15 digits'),
                _field('email', 'Email', keyboard: TextInputType.emailAddress),
                _field('fssai', 'FSSAI licence no.', keyboard: TextInputType.number,
                    validator: (v) => v!.isEmpty || RegExp(r'^\d{14}$').hasMatch(v) ? null : '14 digits'),
                // Also drives the payment QR in the app bar.
                _field('upi', 'UPI ID', keyboard: TextInputType.emailAddress, validator: (v) => v!.isEmpty
                    ? (_showUpiQr ? 'Needed for the QR' : null)
                    : (RegExp(r'^[a-zA-Z0-9._-]{2,64}@[a-zA-Z][a-zA-Z0-9.]{1,30}$').hasMatch(v) ? null : 'e.g. shopname@okhdfcbank')),
              ]),

              _Section('GST', [
                _switch('Charge GST', 'Tax on orders and invoices. Needs the company GSTIN.', _gst, (v) => setState(() => _gst = v)),
                _field('gstin', 'Company GSTIN', max: 15, caps: true,
                    validator: (v) => v!.isEmpty
                        ? (_gst ? 'Needed when GST is on' : null)
                        : (gstinValid(v.toUpperCase()) ? null : 'Invalid GSTIN. Check the 15 characters.')),
                if (s.stateCode != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text('State: ${s.stateCode} – ${gstStates[s.stateCode] ?? ''}',
                        style: const TextStyle(color: Colors.black54)),
                  ),
              ]),

              _Section('Invoicing', [
                _switch('Invoices', 'Orders are invoiced before they are marked delivered.', _invoicing,
                    (v) => setState(() { _invoicing = v; if (!v) _van = false; })),
                _field('prefix', 'Invoice number prefix', max: 6, caps: true,
                    validator: (v) => RegExp(r'^[A-Za-z0-9]{1,6}$').hasMatch(v!) ? null : '1–6 letters or digits'),
                _switch('Van sales',
                    s.allowVanSales ? 'SOs and ASMs invoice at the shop, offline too.' : 'Not part of your plan. Contact support to add it.',
                    _van, _invoicing && (s.allowVanSales || _van) ? (v) => setState(() => _van = v) : null),
                _switch('Round off totals', 'Round each invoice to the nearest rupee.', _roundOff, (v) => setState(() => _roundOff = v)),
              ]),

              _Section('Stock', [
                _switch('Godown stock', 'Stock goes down when goods are sold. Off: with van sales on, only van stock is kept.', _inventory,
                    (v) => setState(() { _inventory = v; if (!v) _batches = false; })),
                _switch('Batches and expiry', 'Sell the batch that expires first.', _batches,
                    _inventory ? (v) => setState(() => _batches = v) : null),
              ]),

              _Section('Pricing', [
                _switch('Staff can change prices', 'Off: orders always use the list price.', _staffPrice,
                    (v) => setState(() => _staffPrice = v)),
              ]),

              _Section('Order approval', [
                _field('approval', 'Approve staff orders over (₹)', keyboard: TextInputType.number,
                    validator: (v) => v!.isEmpty || (double.tryParse(v) ?? 0) >= 1 ? null : 'A whole amount, or blank for no approval'),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text('Blank: no approval. Set: orders over it, or over a shop\'s credit limit, wait for an admin.',
                      style: TextStyle(color: Colors.black54, fontSize: 12)),
                ),
              ]),

              _Section('Retailers', [
                _switch('Retailer ordering', 'Shops order from their own link, at their price list. You accept each order.',
                    _portal, (v) => setState(() => _portal = v)),
              ]),

              _Section('Printing', [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SegmentedButton<String>(
                    segments: const [ButtonSegment(value: 'a4', label: Text('A4')), ButtonSegment(value: 'a5', label: Text('A5'))],
                    selected: {_paper},
                    onSelectionChanged: (v) => setState(() => _paper = v.first),
                  ),
                ),
                _check('Logo', _showLogo, (v) => _showLogo = v),
                _check('HSN tax summary', _showHsn, (v) => _showHsn = v),
                _check('MRP column', _showMrp, (v) => _showMrp = v),
                _check('Signature box', _showSignature, (v) => _showSignature = v),
                _check('Terms', _showTerms, (v) => _showTerms = v),
                if (_showTerms) _field('terms', 'Terms text', max: 500, lines: 3),
                _check('UPI payment QR', _showUpiQr, (v) => _showUpiQr = v),
                _check('Bank details', _showBank, (v) => _showBank = v),
                if (_showBank) ...[
                  _field('acName', 'Account name', max: 100),
                  _field('acNo', 'Account number', keyboard: TextInputType.number, max: 20),
                  _field('bank', 'Bank', max: 100),
                  _field('branch', 'Branch', max: 100),
                  _field('ifsc', 'IFSC', caps: true, max: 11),
                ],
                // Per device, not saved with the company.
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.print_outlined),
                  title: const Text('Thermal printer on this device'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettingsScreen())),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _logoRow(CompanySettings s) {
    final url = s.logoUrl;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: const Color(0xFFFFF3E8),
            backgroundImage: url != null ? NetworkImage(url, headers: fileHeaders(url)) : null,
            child: url == null ? const Icon(Icons.store_rounded, color: _kOrange) : null,
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: _pickLogo,
            icon: const Icon(Icons.image_outlined, size: 18),
            label: Text(url == null ? 'Add logo' : 'Change logo'),
          ),
        ],
      ),
    );
  }

  Widget _field(String key, String label,
      {int? max, int lines = 1, bool required = false, bool caps = false, TextInputType? keyboard,
      String? Function(String?)? validator}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _c[key],
        maxLength: max,
        maxLines: lines,
        keyboardType: keyboard,
        textCapitalization: caps ? TextCapitalization.characters : TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
        validator: (v) {
          final t = v?.trim() ?? '';
          if (required && t.isEmpty) return '$label is required';
          return validator?.call(t);
        },
      ),
    );
  }

  Widget _switch(String title, String subtitle, bool value, ValueChanged<bool>? onChanged) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        activeThumbColor: _kOrange,
        title: Text(title),
        subtitle: Text(subtitle),
        value: value,
        onChanged: onChanged,
      );

  Widget _check(String title, bool value, void Function(bool) set) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(title),
        value: value,
        onChanged: (v) => setState(() => set(v ?? false)),
      );
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Section(this.title, this.children);

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFFEEEEEE))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFFFF3E8), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        const Icon(Icons.lock_outline, size: 18, color: _kOrange),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ]),
    );
  }
}
