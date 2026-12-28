import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/repository/invoice_repo.dart';

class InvoiceUsecase {
  final InvoiceRepository repository;
  InvoiceUsecase(this.repository);

  Future<List<Invoice>> list(Map<String, dynamic> query) => repository.list(query);
  Future<Invoice> get(int invoiceId) => repository.get(invoiceId);
  Future<int> createFromOrder(Map<String, dynamic> body) => repository.createFromOrder(body);
  Future<void> cancel(int invoiceId, String reason) => repository.cancel(invoiceId, reason);
  Future<void> markPrinted(int invoiceId) => repository.markPrinted(invoiceId);
  Future<void> releaseSeries(int employeeId) => repository.releaseSeries(employeeId);
  Future<VanSeries> refreshSeries() => repository.refreshSeries();
  Future<void> claimSeries() => repository.claimSeries();
  Future<String> takeNextNumber([String kind = 'invoice']) => repository.takeNextNumber(kind);
  Future<void> queueVanSale(QueuedInvoice invoice) => repository.queueVanSale(invoice);
  Future<int> syncVanSales() => repository.syncVanSales();
  Future<List<QueuedInvoice>> vanSales(String status) => repository.vanSales(status);
  Future<void> resolveVanSale(String localId, {required bool retry}) => repository.resolveVanSale(localId, retry: retry);

  Future<ShopStatement> statement(int shopId, {String? from, String? to}) => repository.statement(shopId, from: from, to: to);
  Future<List<OutstandingShop>> outstanding(Map<String, dynamic> query) => repository.outstanding(query);
  Future<List<Receipt>> receipts(Map<String, dynamic> query) => repository.receipts(query);
  Future<Receipt> receipt(int receiptId) => repository.receipt(receiptId);
  Future<int> createReceipt(Map<String, dynamic> body) => repository.createReceipt(body);
  Future<void> cancelReceipt(int receiptId, String reason) => repository.cancelReceipt(receiptId, reason);
  Future<List<CreditNote>> creditNotes(Map<String, dynamic> query) => repository.creditNotes(query);
  Future<CreditNote> creditNote(int cnId) => repository.creditNote(cnId);
  Future<int> createCreditNote(Map<String, dynamic> body) => repository.createCreditNote(body);
  Future<void> cancelCreditNote(int cnId, String reason) => repository.cancelCreditNote(cnId, reason);
}
