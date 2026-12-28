// Backend responses that used to break parsing in the admin view. Each map is
// the shape the API really sends (backend/src/services/*.js).
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/domain/models/attendance.dart';
import 'package:order_booking_app/domain/models/employee.dart';
import 'package:order_booking_app/domain/models/employeeMap.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/order_item.dart';
import 'package:order_booking_app/domain/models/orders.dart';

void main() {
  test('an order line without a unit parses, and is sent as null (not 0)', () {
    final order = Order.fromJson({
      'order_id': 1, 'order_date': '2026-12-20T10:00:00.000Z', 'shop_id': 1, 'shop_name': 'S',
      'employee_id': 2, 'emp_name': 'E', 'total_price': 10, 'company_id': 'C00001', 'is_delivered': 0,
      'items': [
        {'order_item_id': 1, 'product_id': 1, 'product_name': 'Tea', 'sub_item_id': null,
         'quantity': 1, 'price': 10, 'total_price': 10, 'measuring_unit': null},
      ],
    });
    expect(order.items.single.subItemId, isNull);
    final sent = OrderItem(productId: 1, productUnit: '', price: 10, quantity: 1).toJson();
    expect(sent['sub_item_id'], isNull);
  });

  test("an admin's field account (no mobile) parses", () {
    final e = EmployeeLogin.fromJson({
      'emp_id': 1, 'emp_name': 'Admin', 'emp_mobile': null, 'role_id': 1, 'company_id': 'C00001', 'active_status': 0,
    });
    expect(e.empMobile, isNull);
  });

  test('a day closed by auto check-out has no check-out point and no crash', () {
    final day = EmployeeMap.fromJson({
      'polyline': null, 'emp_id': 2, 'total_distance_km': null, 'checkIn': '15.8,73.6', 'checkout': null,
      'checkInDate': '2026-12-20T09:00:00.000', 'checkOutDate': '2026-12-20T23:59:00.000',
      'shops': [
        {'shop_name': 'S', 'latitude': 15.8, 'longitude': 73.6, 'punchIn': '2026-12-20T10:00:00.000', 'punchOut': null},
      ],
    });
    expect(day.checkInLatLng, [15.8, 73.6]);
    expect(day.checkOutLatLng, isEmpty);
    expect(day.total_distance_km, 0);
    expect(day.shops.single.punchOut, '');
  });

  test('the attendance report carries the role, so admins can be listed', () {
    final r = AttendanceReport.fromJson({
      'company_id': 'C00001', 'emp_id': 1, 'emp_name': 'Admin', 'role_id': 1, 'month': '2026-12',
      'total_working_days': 1, 'total_hours': 2.5, 'total_distance_km': 3.2,
    });
    expect(r.roleId, 1);
  });

  test("an order's price list is read and sent; a line's scheme is read, not sent", () {
    final order = Order.fromJson({
      'order_id': 1, 'order_date': '2026-12-20', 'shop_id': 1, 'employee_id': 2, 'total_price': 10, 'price_list_id': 4,
      'items': [
        {'product_id': 1, 'quantity': 1, 'price': 10, 'total_price': 10, 'scheme_id': null},
        {'product_id': 1, 'quantity': 1, 'price': 0, 'total_price': 0, 'scheme_id': 9},
      ],
    });
    expect([order.priceListId, order.items[0].schemeId, order.items[1].schemeId, order.items[1].isFree], [4, null, 9, true]);
    expect(order.toJson()['price_list_id'], 4);
    expect(order.items[1].toJson().containsKey('scheme_id'), isFalse);
  });

  test("an invoice line's scheme name labels a free line", () {
    InvoiceItem item(double price, String? scheme) => InvoiceItem.fromJson({
          'quantity': 1, 'price': price, 'taxable_amount': 0, 'tax_amount': 0, 'total_price': 0, 'scheme_name': scheme,
        });
    expect([item(0, 'Buy 10 get 1').freeLabel, item(0, null).freeLabel, item(5, null).isFree], ['Offer: Buy 10 get 1', 'Free', false]);
  });

  test('a receipt carries its settlement; without one the fields are empty', () {
    final r = Receipt.fromJson({
      'receipt_id': 1, 'receipt_no': 'R1', 'receipt_date': '2026-12-20', 'shop_id': 1, 'total': 1500,
      'previous_balance': 2500, 'balance_after': 1000,
      'settled': [
        {'no': 'Opening balance', 'date': null, 'bill': 800, 'paid': 800, 'due': 0},
        {'no': 'INV-1', 'date': '2026-12-01', 'bill': 1700, 'paid': 700, 'due': 1000},
      ],
    });
    expect([r.previousBalance, r.balanceAfter, r.settled.length, r.settled[0].date, r.settled[1].due], [2500, 1000, 2, null, 1000]);
    final bare = Receipt.fromJson({'receipt_id': 1, 'receipt_no': 'R1', 'receipt_date': '2026-12-20', 'shop_id': 1, 'total': 1});
    expect([bare.previousBalance, bare.settled], [null, isEmpty]);
  });
}
