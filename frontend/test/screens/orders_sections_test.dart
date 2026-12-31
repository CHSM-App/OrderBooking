import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/screens/employee_screen/orders_page.dart';

Order _order({int? serverId = 1, String? status = 'booked', int? delivered, int? invoiceId, String? deliveryDate,
        double total = 100, double? paid, double? invoiceTotal}) =>
    Order(
      employeeId: 1,
      shopId: 1,
      orderDate: '2026-12-20T10:00:00',
      items: const [],
      totalPrice: total,
      paidAmount: paid,
      invoiceTotal: invoiceTotal,
      serverOrderId: serverId,
      status: status,
      isDelivered: delivered,
      invoiceId: invoiceId,
      deliveryDate: deliveryDate,
    );

String _section(Order o, {bool invoicing = false, bool vanSales = false}) =>
    orderSection(o, today: '2026-12-31', invoicing: invoicing, vanSales: vanSales);

void main() {
  test('orders tabs: delivered is Completed only when paid in full, else Credit', () {
    expect(orderTab(_order(delivered: 1, paid: 100)), 'history');
    expect(orderTab(_order(delivered: 1)), 'credit');
    expect(orderTab(_order(delivered: 1, paid: 40)), 'credit');
    // Owed is the invoice's total once invoiced (rounded off).
    expect(orderTab(_order(delivered: 1, invoiceId: 7, invoiceTotal: 100.4, paid: 100)), 'credit');
    expect(orderTab(_order(delivered: 1, paid: 99.999)), 'history'); // to the paisa
    // Marked delivered on this phone before it synced.
    expect(orderTab(_order(serverId: null, status: null, delivered: 1, paid: 100)), 'history');
  });

  test('orders tabs: cancelled is on none, the rest To Deliver', () {
    expect(orderTab(_order(status: 'cancelled')), 'cancelled');
    expect(orderTab(_order(status: 'cancelled', delivered: 1, paid: 100)), 'cancelled');
    expect(orderTab(_order(paid: 100)), 'open'); // paid in advance, not delivered yet
    expect(_section(_order(delivered: 1)), 'credit');
  });

  test('orders tab: open orders go by what happens next', () {
    expect(_section(_order(serverId: null, status: null)), 'unsent');
    expect(_section(_order(status: 'pending_approval')), 'approval');
    // The office invoices first, unless field staff invoice at delivery (van sales).
    expect(_section(_order(), invoicing: true), 'invoice');
    expect(_section(_order(deliveryDate: '2026-12-31'), invoicing: true, vanSales: true), '2026-12-31');
    expect(_section(_order(status: 'invoiced', invoiceId: 7, deliveryDate: '2027-01-02'), invoicing: true), '2027-01-02');
  });

  test('orders tab: deliveries by day, past days overdue', () {
    expect(_section(_order()), 'undated');
    expect(_section(_order(deliveryDate: '2026-12-28')), 'overdue');
    expect(_section(_order(deliveryDate: '2026-12-31')), '2026-12-31');
    expect(_section(_order(deliveryDate: '2027-01-06')), '2027-01-06');
  });
}
