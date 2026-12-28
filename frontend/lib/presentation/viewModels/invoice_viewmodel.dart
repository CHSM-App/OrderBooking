import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/main.dart' show navigatorKey;
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/usecase/invoice_usecase.dart';

class InvoiceState {
  /// The pages loaded so far of the current filters, newest first.
  final AsyncValue<List<Invoice>> list;
  final bool hasMore;
  final bool loadingMore;
  /// Van sales the server refused (this phone): shown until dealt with.
  final int needsAttention;
  const InvoiceState({this.list = const AsyncValue.loading(), this.hasMore = false, this.loadingMore = false, this.needsAttention = 0});
  InvoiceState copyWith({AsyncValue<List<Invoice>>? list, bool? hasMore, bool? loadingMore, int? needsAttention}) => InvoiceState(
        list: list ?? this.list,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
        needsAttention: needsAttention ?? this.needsAttention,
      );
}

/// Invoices (FEATURE_PLAN Phase 2). Actions throw with the server's reason so
/// screens can show it.
class InvoiceViewModel extends StateNotifier<InvoiceState> {
  final InvoiceUsecase usecase;
  InvoiceViewModel(this.usecase) : super(const InvoiceState());

  static const pageSize = 50;
  Map<String, dynamic> _query = const {};
  // A newer load wins: an answer for older filters (a quick Cancelled toggle) is dropped.
  int _request = 0;
  // Last seen copy of each opened invoice: reopening shows it while it refreshes.
  final _details = <int, Invoice>{};

  /// The first page for these filters (status, q, shop_id, ...). What was on
  /// screen stays there until it arrives.
  Future<void> load([Map<String, dynamic> query = const {}]) async {
    _query = query;
    final request = ++_request;
    state = state.copyWith(
        list: const AsyncValue<List<Invoice>>.loading().copyWithPrevious(state.list), hasMore: false, loadingMore: false);
    try {
      final page = await usecase.list({...query, 'limit': pageSize});
      if (mounted && request == _request) state = state.copyWith(list: AsyncValue.data(page), hasMore: page.length == pageSize);
    } catch (e, st) {
      if (mounted && request == _request) state = state.copyWith(list: AsyncValue.error(e, st));
    }
  }

  /// The next page, when there is one and nothing is loading.
  Future<void> loadMore() async {
    final have = state.list.valueOrNull;
    if (have == null || !state.hasMore || state.loadingMore || state.list.isLoading) return;
    final request = _request;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await usecase.list({..._query, 'limit': pageSize, 'offset': have.length});
      if (!mounted || request != _request) return;
      // Invoices made meanwhile shift the pages: skip one already shown.
      final seen = {for (final i in have) i.invoiceId};
      state = state.copyWith(
        list: AsyncValue.data([...have, ...page.where((i) => seen.add(i.invoiceId))]),
        hasMore: page.length == pageSize,
        loadingMore: false,
      );
    } catch (_) {
      if (mounted && request == _request) state = state.copyWith(loadingMore: false); // scrolling again retries
    }
  }

  Invoice? cached(int invoiceId) => _details[invoiceId];
  Future<Invoice> get(int invoiceId) async => _details[invoiceId] = await usecase.get(invoiceId);
  Future<int> createFromOrder(Map<String, dynamic> body) => usecase.createFromOrder(body);
  Future<void> cancel(int invoiceId, String reason) async {
    await usecase.cancel(invoiceId, reason);
    _details.remove(invoiceId);
  }
  Future<void> markPrinted(int invoiceId) => usecase.markPrinted(invoiceId);
  Future<void> releaseSeries(int employeeId) => usecase.releaseSeries(employeeId);

  // ── Van sales on this phone ──────────────────────────────────────────────
  Future<VanSeries> refreshSeries() => usecase.refreshSeries();
  /// The next number of [kind] from this phone's series. When the series is
  /// on another phone (a new phone, or the app reinstalled), asks whoever is
  /// billing to move it here and, if they do, carries on. Declined: a
  /// StateError with the server's message, as the callers expect.
  Future<String> takeNextNumber([String kind = 'invoice']) async {
    try {
      return await usecase.takeNextNumber(kind);
    } on ApiException catch (e) {
      if (e.code != 'SERIES_OTHER_DEVICE') rethrow;
      if (!await _askToMoveSeries()) throw StateError(e.message);
      await usecase.claimSeries();
      return usecase.takeNextNumber(kind);
    }
  }

  /// Queues a printed van sale and starts sending it, without waiting: on a
  /// weak signal the upload must not hold up printing at the shop.
  Future<void> queueVanSale(QueuedInvoice invoice) async {
    await usecase.queueVanSale(invoice);
    syncVanSales().ignore(); // catches its own errors; offline it stays queued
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

// Asked where a number is needed (the app's navigator: no screen passes a
// context down here), so whoever is billing sees why and decides.
Future<bool> _askToMoveSeries() async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;
  return await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Use this phone for bill numbers?'),
          content: const Text('Your bill and receipt numbers are set to another phone (a new phone, or the app was '
              'reinstalled). If the old phone still has van sales or payments to send, sync it first, or their '
              'numbers can repeat.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Use this phone')),
          ],
        ),
      ) ??
      false;
}
