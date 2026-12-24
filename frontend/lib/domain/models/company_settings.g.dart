// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'company_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CompanySettings _$CompanySettingsFromJson(Map<String, dynamic> json) =>
    CompanySettings(
      companyId: json['company_id'] as String?,
      companyName: json['company_name'] as String?,
      address: json['address'] as String?,
      gstinNo: json['gstin_no'] as String?,
      stateCode: json['state_code'] as String?,
      phone: json['phone'] as String?,
      email: json['email'] as String?,
      fssaiNo: json['fssai_no'] as String?,
      upiId: json['upi_id'] as String?,
      logoUrl: json['logo_url'] as String?,
      invoicePrefix: json['invoice_prefix'] as String? ?? 'INV',
      taRatePerKm: (json['ta_rate_per_km'] as num?)?.toDouble(),
      approvalOverAmount: (json['approval_over_amount'] as num?)?.toDouble(),
      gstEnabled: json['gst_enabled'] as bool? ?? false,
      invoicingEnabled: json['invoicing_enabled'] as bool? ?? false,
      vanSalesEnabled: json['van_sales_enabled'] as bool? ?? false,
      inventoryEnabled: json['inventory_enabled'] as bool? ?? false,
      batchTrackingEnabled: json['batch_tracking_enabled'] as bool? ?? false,
      roundOffEnabled: json['round_off_enabled'] as bool? ?? false,
      staffCanEditPrice: json['staff_can_edit_price'] as bool? ?? true,
      portalEnabled: json['portal_enabled'] as bool? ?? false,
      printSettings: json['print_settings'] == null
          ? const PrintSettings()
          : PrintSettings.fromJson(
              json['print_settings'] as Map<String, dynamic>,
            ),
      plan: json['plan'] as String?,
      maxFieldStaff: (json['max_field_staff'] as num?)?.toInt(),
      trialEndsAt: json['trial_ends_at'] as String?,
      allowVanSales: json['allow_van_sales'] as bool? ?? true,
    );

Map<String, dynamic> _$CompanySettingsToJson(CompanySettings instance) =>
    <String, dynamic>{
      'company_name': instance.companyName,
      'address': instance.address,
      'gstin_no': instance.gstinNo,
      'phone': instance.phone,
      'email': instance.email,
      'fssai_no': instance.fssaiNo,
      'upi_id': instance.upiId,
      'invoice_prefix': instance.invoicePrefix,
      'ta_rate_per_km': instance.taRatePerKm,
      'approval_over_amount': instance.approvalOverAmount,
      'gst_enabled': instance.gstEnabled,
      'invoicing_enabled': instance.invoicingEnabled,
      'van_sales_enabled': instance.vanSalesEnabled,
      'inventory_enabled': instance.inventoryEnabled,
      'batch_tracking_enabled': instance.batchTrackingEnabled,
      'round_off_enabled': instance.roundOffEnabled,
      'staff_can_edit_price': instance.staffCanEditPrice,
      'portal_enabled': instance.portalEnabled,
      'print_settings': instance.printSettings.toJson(),
    };

PrintSettings _$PrintSettingsFromJson(Map<String, dynamic> json) =>
    PrintSettings(
      defaultPaper: json['default_paper'] as String? ?? 'a4',
      showLogo: json['show_logo'] as bool? ?? true,
      showBank: json['show_bank'] as bool? ?? false,
      showUpiQr: json['show_upi_qr'] as bool? ?? false,
      showHsnSummary: json['show_hsn_summary'] as bool? ?? true,
      showMrp: json['show_mrp'] as bool? ?? false,
      showSignature: json['show_signature'] as bool? ?? true,
      showTerms: json['show_terms'] as bool? ?? true,
      termsText: json['terms_text'] as String? ?? '',
      bank: json['bank'] == null
          ? const BankDetails()
          : BankDetails.fromJson(json['bank'] as Map<String, dynamic>),
    );

Map<String, dynamic> _$PrintSettingsToJson(PrintSettings instance) =>
    <String, dynamic>{
      'default_paper': instance.defaultPaper,
      'show_logo': instance.showLogo,
      'show_bank': instance.showBank,
      'show_upi_qr': instance.showUpiQr,
      'show_hsn_summary': instance.showHsnSummary,
      'show_mrp': instance.showMrp,
      'show_signature': instance.showSignature,
      'show_terms': instance.showTerms,
      'terms_text': instance.termsText,
      'bank': instance.bank.toJson(),
    };

BankDetails _$BankDetailsFromJson(Map<String, dynamic> json) => BankDetails(
  accountName: json['account_name'] as String? ?? '',
  accountNo: json['account_no'] as String? ?? '',
  bankName: json['bank_name'] as String? ?? '',
  branch: json['branch'] as String? ?? '',
  ifsc: json['ifsc'] as String? ?? '',
);

Map<String, dynamic> _$BankDetailsToJson(BankDetails instance) =>
    <String, dynamic>{
      'account_name': instance.accountName,
      'account_no': instance.accountNo,
      'bank_name': instance.bankName,
      'branch': instance.branch,
      'ifsc': instance.ifsc,
    };
