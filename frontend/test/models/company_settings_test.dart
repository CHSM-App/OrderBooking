// Company settings (FEATURE_PLAN Phase 0): the GSTIN check mirrors
// backend/src/lib/gst.js (same cases as backend/test/unit/settings.test.js),
// and the model reads GET api/settings as the backend sends it.
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';

void main() {
  test('gstinValid matches the backend', () {
    expect(gstinValid('27AAPFU0939F1ZV'), isTrue);
    expect(gstinValid('27AAPFU0939F1ZX'), isFalse, reason: 'wrong checksum');
    expect(gstinValid('25AAPFU0939F1ZV'), isFalse, reason: 'no state 25');
    expect(gstinValid('27aapfu0939f1zv'), isFalse, reason: 'callers upper-case first');
    expect(gstinValid(''), isFalse);
  });

  test('settings parse; a missing print_settings key falls back to its default', () {
    final s = CompanySettings.fromJson({
      'company_id': 'C00001', 'company_name': 'Vtech', 'address': null, 'gstin_no': '27AAPFU0939F1ZV',
      'state_code': '27', 'phone': null, 'email': null, 'fssai_no': null, 'upi_id': null, 'logo_url': null,
      'invoice_prefix': 'INV', 'ta_rate_per_km': null,
      'gst_enabled': true, 'invoicing_enabled': false, 'van_sales_enabled': false, 'inventory_enabled': false,
      'batch_tracking_enabled': false, 'round_off_enabled': false, 'staff_can_edit_price': true,
      'print_settings': {
        'default_paper': 'a5', 'show_logo': true, 'show_bank': false, 'show_upi_qr': false, 'show_hsn_summary': true,
        'show_signature': true, 'show_terms': true, 'terms_text': '',
        'bank': {'account_name': '', 'account_no': '', 'bank_name': '', 'branch': '', 'ifsc': ''},
      },
    });
    expect(s.gstEnabled, isTrue);
    expect(s.printSettings.defaultPaper, 'a5');
    expect(s.printSettings.showMrp, isFalse, reason: 'missing key -> default');
    final out = s.toJson();
    expect(out.containsKey('state_code'), isFalse, reason: 'read-only fields are not sent');
    expect((out['print_settings'] as Map)['bank'], isA<Map>(), reason: 'nested objects become JSON, not instances');
  });

  test('before loading, the app assumes every switch off (today\'s flow)', () {
    const d = CompanySettings.defaults;
    expect([d.gstEnabled, d.invoicingEnabled, d.vanSalesEnabled, d.inventoryEnabled], everyElement(isFalse));
    expect(d.staffCanEditPrice, isTrue);
  });

  test('copyWith keeps the billing fields (the offline queue copies the shop)', () {
    final shop = ShopDetails(companyId: 'C00001', gstin: '27AAPFU0939F1ZV', pincode: '416516');
    final queued = shop.copyWith(localId: 'x', isSynced: false);
    expect(queued.gstin, '27AAPFU0939F1ZV');
    expect(queued.pincode, '416516');
  });
}
