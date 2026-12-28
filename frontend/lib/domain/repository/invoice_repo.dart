import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';

/// Invoices (Phase 2) and shop accounts (Phase 4): one repository, since
/// the phone's number series and offline queue serve all of them.
abstract class InvoiceRepository {
  Future<List<Invoice>> list(Map<String, dynamic> query);
  Future<Invoice> get(int invoiceId);

  /// Admin: invoice a booked order. Returns the new invoice id.
  Future<int> createFromOrder(Map<String, dynamic> body);
  Future<void> cancel(int invoiceId, String reason);
  Future<void> markPrinted(int invoiceId);
  Future<void> releaseSeries(int employeeId);

  // ── This phone's documents ───────────────────────────────────────────────
  /// Refreshes this phone's series (invoices, receipts, credit notes) from the
  /// server, binding them to this phone on first use. Throws when they are
  /// tied to another phone. Returns the invoice series.
  Future<VanSeries> refreshSeries();

  /// Moves this user's series to this phone (a new phone, or a reinstall).
  Future<void> claimSeries();

  /// The next number of [kind] (invoice | receipt | credit_note); marks it used on this phone.
  /// Throws ApiException SERIES_OTHER_DEVICE when the series is on another phone.
  Future<String> takeNextNumber([String kind = 'invoice']);

  /// Queues a printed document; it syncs with [syncVanSales].
  Future<void> queueVanSale(QueuedInvoice invoice);

  /// Sends queued documents, invoices first. Returns how many need attention.
  Future<int> syncVanSales();

  Future<List<QueuedInvoice>> vanSales(String status);

  /// A refused document: back in the queue ([retry]) or dropped from the phone.
  Future<void> resolveVanSale(String localId, {required bool retry});

  // ── Shop accounts (online) ───────────────────────────────────────────────
  Future<ShopStatement> statement(int shopId, {String? from, String? to});
  Future<List<OutstandingShop>> outstanding(Map<String, dynamic> query);
  Future<List<Receipt>> receipts(Map<String, dynamic> query);
  Future<Receipt> receipt(int receiptId);
  /// Admin: an office receipt. Returns its id.
  Future<int> createReceipt(Map<String, dynamic> body);
  Future<void> cancelReceipt(int receiptId, String reason);
  Future<List<CreditNote>> creditNotes(Map<String, dynamic> query);
  Future<CreditNote> creditNote(int cnId);
  /// Admin: an office credit note. Returns its id.
  Future<int> createCreditNote(Map<String, dynamic> body);
  Future<void> cancelCreditNote(int cnId, String reason);
}
