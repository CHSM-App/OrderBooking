import 'package:json_annotation/json_annotation.dart';

part 'company_settings.g.dart';

/// Company profile and feature switches: GET/PUT api/settings
/// (backend/src/services/settings.js). Every switch is off by default except
/// [staffCanEditPrice]; a switch that is off hides its feature everywhere.
@JsonSerializable(explicitToJson: true)
class CompanySettings {
  @JsonKey(name: 'company_id', includeToJson: false)
  final String? companyId;
  @JsonKey(name: 'company_name')
  final String? companyName;
  final String? address;
  @JsonKey(name: 'gstin_no')
  final String? gstinNo;
  /// From the GSTIN on the server; read-only here.
  @JsonKey(name: 'state_code', includeToJson: false)
  final String? stateCode;
  final String? phone;
  final String? email;
  @JsonKey(name: 'fssai_no')
  final String? fssaiNo;
  @JsonKey(name: 'upi_id')
  final String? upiId;
  @JsonKey(name: 'logo_url', includeToJson: false)
  final String? logoUrl;
  @JsonKey(name: 'invoice_prefix')
  final String invoicePrefix;
  @JsonKey(name: 'ta_rate_per_km')
  final double? taRatePerKm;
  /// Order approval (Phase 9): staff orders over this, or over a shop's
  /// credit limit, wait for an admin. Null = off.
  @JsonKey(name: 'approval_over_amount')
  final double? approvalOverAmount;

  @JsonKey(name: 'gst_enabled')
  final bool gstEnabled;
  @JsonKey(name: 'invoicing_enabled')
  final bool invoicingEnabled;
  /// Needs [invoicingEnabled].
  @JsonKey(name: 'van_sales_enabled')
  final bool vanSalesEnabled;
  @JsonKey(name: 'inventory_enabled')
  final bool inventoryEnabled;
  /// Needs [inventoryEnabled].
  @JsonKey(name: 'batch_tracking_enabled')
  final bool batchTrackingEnabled;
  @JsonKey(name: 'round_off_enabled')
  final bool roundOffEnabled;
  @JsonKey(name: 'staff_can_edit_price')
  final bool staffCanEditPrice;
  /// Shops can order from their own link (Phase 8).
  @JsonKey(name: 'portal_enabled')
  final bool portalEnabled;

  @JsonKey(name: 'print_settings')
  final PrintSettings printSettings;

  // The plan (Phase 7): set by the superadmin, read-only here.
  @JsonKey(includeToJson: false)
  final String? plan;
  /// Active SOs and ASMs allowed; null = no limit.
  @JsonKey(name: 'max_field_staff', includeToJson: false)
  final int? maxFieldStaff;
  @JsonKey(name: 'trial_ends_at', includeToJson: false)
  final String? trialEndsAt;
  @JsonKey(name: 'allow_van_sales', includeToJson: false)
  final bool allowVanSales;

  const CompanySettings({
    this.companyId,
    this.companyName,
    this.address,
    this.gstinNo,
    this.stateCode,
    this.phone,
    this.email,
    this.fssaiNo,
    this.upiId,
    this.logoUrl,
    this.invoicePrefix = 'INV',
    this.taRatePerKm,
    this.approvalOverAmount,
    this.gstEnabled = false,
    this.invoicingEnabled = false,
    this.vanSalesEnabled = false,
    this.inventoryEnabled = false,
    this.batchTrackingEnabled = false,
    this.roundOffEnabled = false,
    this.staffCanEditPrice = true,
    this.portalEnabled = false,
    this.printSettings = const PrintSettings(),
    this.plan,
    this.maxFieldStaff,
    this.trialEndsAt,
    this.allowVanSales = true,
  });

  /// What the app assumes before the first successful load: today's flow.
  static const defaults = CompanySettings();

  factory CompanySettings.fromJson(Map<String, dynamic> json) => _$CompanySettingsFromJson(json);
  Map<String, dynamic> toJson() => _$CompanySettingsToJson(this);
}

/// Mirrors backend/src/lib/printSettings.js.
@JsonSerializable(explicitToJson: true)
class PrintSettings {
  /// 'a4' or 'a5'.
  @JsonKey(name: 'default_paper')
  final String defaultPaper;
  @JsonKey(name: 'show_logo')
  final bool showLogo;
  @JsonKey(name: 'show_bank')
  final bool showBank;
  @JsonKey(name: 'show_upi_qr')
  final bool showUpiQr;
  @JsonKey(name: 'show_hsn_summary')
  final bool showHsnSummary;
  @JsonKey(name: 'show_mrp')
  final bool showMrp;
  @JsonKey(name: 'show_signature')
  final bool showSignature;
  @JsonKey(name: 'show_terms')
  final bool showTerms;
  @JsonKey(name: 'terms_text')
  final String termsText;
  final BankDetails bank;

  const PrintSettings({
    this.defaultPaper = 'a4',
    this.showLogo = true,
    this.showBank = false,
    this.showUpiQr = false,
    this.showHsnSummary = true,
    this.showMrp = false,
    this.showSignature = true,
    this.showTerms = true,
    this.termsText = '',
    this.bank = const BankDetails(),
  });

  factory PrintSettings.fromJson(Map<String, dynamic> json) => _$PrintSettingsFromJson(json);
  Map<String, dynamic> toJson() => _$PrintSettingsToJson(this);
}

@JsonSerializable()
class BankDetails {
  @JsonKey(name: 'account_name')
  final String accountName;
  @JsonKey(name: 'account_no')
  final String accountNo;
  @JsonKey(name: 'bank_name')
  final String bankName;
  final String branch;
  final String ifsc;

  const BankDetails({
    this.accountName = '',
    this.accountNo = '',
    this.bankName = '',
    this.branch = '',
    this.ifsc = '',
  });

  factory BankDetails.fromJson(Map<String, dynamic> json) => _$BankDetailsFromJson(json);
  Map<String, dynamic> toJson() => _$BankDetailsToJson(this);
}

final _gstinRe = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z]$');
const _gstinChars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

/// Format, a known state, and the 15th-character checksum. Mirrors
/// backend/src/lib/gst.js gstinValid, so a shop added offline with a typo is
/// caught here, not rejected later at sync.
bool gstinValid(String g) {
  if (!_gstinRe.hasMatch(g) || !gstStates.containsKey(g.substring(0, 2))) return false;
  var sum = 0;
  for (var i = 0; i < 14; i++) {
    final p = _gstinChars.indexOf(g[i]) * (i.isOdd ? 2 : 1);
    sum += p ~/ 36 + p % 36;
  }
  return _gstinChars[(36 - sum % 36) % 36] == g[14];
}

/// GST state codes, for showing a state name (mirrors backend/src/lib/gst.js STATES).
const gstStates = {
  '01': 'Jammu and Kashmir', '02': 'Himachal Pradesh', '03': 'Punjab', '04': 'Chandigarh',
  '05': 'Uttarakhand', '06': 'Haryana', '07': 'Delhi', '08': 'Rajasthan', '09': 'Uttar Pradesh',
  '10': 'Bihar', '11': 'Sikkim', '12': 'Arunachal Pradesh', '13': 'Nagaland', '14': 'Manipur',
  '15': 'Mizoram', '16': 'Tripura', '17': 'Meghalaya', '18': 'Assam', '19': 'West Bengal',
  '20': 'Jharkhand', '21': 'Odisha', '22': 'Chhattisgarh', '23': 'Madhya Pradesh', '24': 'Gujarat',
  '26': 'Dadra and Nagar Haveli and Daman and Diu', '27': 'Maharashtra', '29': 'Karnataka',
  '30': 'Goa', '31': 'Lakshadweep', '32': 'Kerala', '33': 'Tamil Nadu', '34': 'Puducherry',
  '35': 'Andaman and Nicobar Islands', '36': 'Telangana', '37': 'Andhra Pradesh', '38': 'Ladakh',
  '97': 'Other Territory', '99': 'Centre Jurisdiction',
};
