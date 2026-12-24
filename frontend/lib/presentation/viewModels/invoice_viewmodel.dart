import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/usecase/invoice_usecase.dart';

class InvoiceState {
  final AsyncValue<List<Invoice>> list;
  /// Van sales the server refused (this phone): shown until dealt with.
  final int needsAttention;
  const InvoiceState({this.list = const AsyncValue.loading(), this.needsAttention = 0});
  InvoiceState copyWith({AsyncValue<List<Invoice>>? list, int? needsAttention}) =>
      InvoiceState(list: list ?? this.list, needsAttention: needsAttention ?? this.needsAttention);
}

/// Invoices (FEATURE_PLAN Phase 2). Actions throw with the server's reason so
/// screens can show it.
class InvoiceViewModel extends StateNotifier<InvoiceState> {
  final InvoiceUsecase usecase;
  InvoiceViewModel(this.usecase) : super(const InvoiceState());

  Future<void> load([Map<String, dynamic> query = const {}]) async {
    state = state.copyWith(list: const AsyncValue.loading());
    try {
      final list = await usecase.list(query);
      if (mounted) state = state.copyWith(list: AsyncValue.data(list));
    } catch (e, st) {
      if (mounted) state = state.copyWith(list: AsyncValue.error(e, st));
    }
  }

  Future<Invoice> get(int invoiceId) => usecase.get(invoiceId);
  Future<int> createFromOrder(Map<String, dynamic> body) => usecase.createFromOrder(body);
  Future<void> cancel(int invoiceId, String reason) => usecase.cancel(invoiceId, reason);
  Future<void> markPrinted(int invoiceId) => usecase.markPrinted(invoiceId);
  Future<void> releaseSeries(int employeeId) => usecase.releaseSeries(employeeId);

  // ── Van sales on this phone ──────────────────────────────────────────────
  Future<VanSeries> refreshSeries() => usecase.refreshSeries();
  Future<String> takeNextNumber([String kind = 'invoice']) => usecase.takeNextNumber(kind);

  /// Queues a printed van sale and tries to send it at once.
  Future<void> queueVanSale(QueuedInvoice invoice) async {
    await usecase.queueVanSale(invoice);
    await syncVanSales();
  }

  Future<void> syncVanSales() async {
    try {
      final n = await usecase.syncVanSales();
      if (mounted) state = state.copyWith(needsAttention: n);
    } catch (_) {
      // Offline: they stay queued.
    }
  }

  Future<List<QueuedInvoice>> vanSales(String status) => usecase.vanSales(status);

  /// Retry (after the admin fixed the cause) or discard a refused van sale.
  Future<void> resolveVanSale(String localId, {required bool retry}) async {
    await usecase.resolveVanSale(localId, retry: retry);
    await syncVanSales();
    // Offline retry: the count still has to drop.
    final n = (await usecase.vanSales('attention')).length;
    if (mounted) state = state.copyWith(needsAttention: n);
  }

  // ── Shop accounts (Phase 4; online) ──────────────────────────────────────
  Future<ShopStatement> statement(int shopId, {String? from, String? to}) => usecase.statement(shopId, from: from, to: to);
  Future<List<OutstandingShop>> outstanding(Map<String, dynamic> query) => usecase.outstanding(query);
  Future<List<Receipt>> receipts(Map<String, dynamic> query) => usecase.receipts(query);
  Future<Receipt> receipt(int receiptId) => usecase.receipt(receiptId);
  Future<int> createReceipt(Map<String, dynamic> body) => usecase.createReceipt(body);
  Future<void> cancelReceipt(int receiptId, String reason) => usecase.cancelReceipt(receiptId, reason);
  Future<List<CreditNote>> creditNotes(Map<String, dynamic> query) => usecase.creditNotes(query);
  Future<CreditNote> creditNote(int cnId) => usecase.creditNote(cnId);
  Future<int> createCreditNote(Map<String, dynamic> body) => usecase.createCreditNote(body);
  Future<void> cancelCreditNote(int cnId, String reason) => usecase.cancelCreditNote(cnId, reason);
}
