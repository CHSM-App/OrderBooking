import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/offline_invoice_dao.dart';
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/repository/invoice_repo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class InvoiceImpl implements InvoiceRepository {
  /// This phone's series per document kind (one binding holds all three).
  static const _seriesKeys = {'invoice': 'van_series', 'receipt': 'receipt_series', 'credit_note': 'cn_series'};
  static const _deviceKey = 'device_id';

  final ApiService api;
  final OfflineInvoiceDao local;
  InvoiceImpl(this.api, this.local);

  @override
  Future<List<Invoice>> list(Map<String, dynamic> query) => api.getInvoices(query);

  @override
  Future<Invoice> get(int invoiceId) => api.getInvoice(invoiceId);

  @override
  Future<int> createFromOrder(Map<String, dynamic> body) async =>
      ((await api.createInvoice(body)) as Map)['invoice_id'] as int;

  @override
  Future<void> cancel(int invoiceId, String reason) => api.cancelInvoice(invoiceId, {'reason': reason});

  @override
  Future<void> markPrinted(int invoiceId) => api.markInvoicePrinted(invoiceId);

  @override
  Future<void> releaseSeries(int employeeId) => api.releaseVanSeries({'employee_id': employeeId});

  /// This phone's id for the series binding: made once, kept. On Android it is
  /// the app's id on this phone (ANDROID_ID), which outlives a reinstall or
  /// cleared data, so those keep the phone's numbers. A phone that already has
  /// an id keeps it (its series is bound to that one).
  static Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.getString(_deviceKey);
    if (kept != null) return kept;
    String? android;
    if (Platform.isAndroid) {
      try {
        android = await const MethodChannel('retailpulse/native').invokeMethod<String>('deviceId');
      } catch (_) {}
    }
    final id = (android ?? '').isEmpty ? const Uuid().v4() : 'android:$android';
    await prefs.setString(_deviceKey, id);
    return id;
  }

  @override
  Future<void> claimSeries() async {
    await api.claimVanSeries({'device_id': await deviceId()});
    await refreshSeries();
  }

  Future<VanSeries?> _stored(String kind) async {
    final raw = (await SharedPreferences.getInstance()).getString(_seriesKeys[kind]!);
    return raw == null ? null : VanSeries.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> _store(String kind, VanSeries s) async =>
      (await SharedPreferences.getInstance()).setString(_seriesKeys[kind]!, jsonEncode(s.toJson()));

  @override
  Future<VanSeries> refreshSeries() async {
    final dynamic res;
    try {
      res = await api.getVanSeries(await deviceId());
    } catch (e) {
      // Another phone holds the series: stop numbering here, or both would print the same numbers.
      final err = toAppException(e);
      if (err is ApiException && err.code == 'SERIES_OTHER_DEVICE') {
        final prefs = await SharedPreferences.getInstance();
        for (final k in _seriesKeys.values) {
          await prefs.remove(k);
        }
      }
      rethrow;
    }
    final body = Map<String, dynamic>.from(res as Map);
    VanSeries? invoiceSeries;
    for (final (kind, json) in [('invoice', body), ('receipt', body['receipts']), ('credit_note', body['credit_notes'])]) {
      if (json == null) continue; // an older server: invoices only
      final server = VanSeries.fromJson(Map<String, dynamic>.from(json as Map));
      final mine = await _stored(kind);
      // Another account on this phone before: start from the server's.
      final merged = mine == null || mine.series != server.series ? server : mine.merge(server);
      await _store(kind, merged);
      invoiceSeries ??= merged;
    }
    return invoiceSeries!;
  }

  @override
  Future<String> takeNextNumber([String kind = 'invoice']) async {
    var s = await _stored(kind);
    if (s == null) {
      // The start-up fetch failed or never ran: fetch now, and say why if it can't.
      try {
        await refreshSeries();
      } catch (e) {
        final err = toAppException(e);
        // On another phone: the caller may move it here (claimSeries).
        if (err is ApiException && err.code == 'SERIES_OTHER_DEVICE') throw err;
        throw StateError(err is NetworkException
            ? 'This phone\'s number series is not loaded yet. Connect to the internet once, then try again.'
            : errorMessage(e));
      }
      s = await _stored(kind);
      if (s == null) throw StateError('The server did not send this phone\'s $kind series. Update the server, then try again.');
    }
    final (no, after) = s.next(nowIst());
    await _store(kind, after);
    return no;
  }

  @override
  Future<void> queueVanSale(QueuedInvoice invoice) => local.insert(invoice);

  static Future<void>? _syncing;

  @override
  Future<int> syncVanSales() async {
    await (_syncing ??= _sync().whenComplete(() => _syncing = null));
    return (await local.byStatus('attention')).length;
  }

  Future<void> _sync() async {
    final device = await deviceId();
    for (final q in await local.byStatus('pending')) {
      try {
        final body = {...q.payload, 'device_id': device};
        final res = (await switch (q.kind) {
          'receipt' => api.createReceipt(body),
          'credit_note' => api.createCreditNote(body),
          _ => api.createVanInvoice(body),
        }) as Map;
        await local.markSynced(q.localId, (res['invoice_id'] ?? res['receipt_id'] ?? res['cn_id']) as int);
      } catch (e) {
        // A refusal (duplicate number, wrong series...) will not fix itself:
        // show it instead of retrying forever. Offline: try again later.
        if (isPermanentFailure(e)) {
          await local.markAttention(q.localId, errorMessage(e));
        } else {
          return;
        }
      }
    }
    await local.purgeOldSynced();
  }

  @override
  Future<List<QueuedInvoice>> vanSales(String status) => local.byStatus(status);

  @override
  Future<void> resolveVanSale(String localId, {required bool retry}) =>
      retry ? local.requeue(localId) : local.delete(localId);

  // ── Shop accounts (Phase 4) ──────────────────────────────────────────────
  @override
  Future<ShopStatement> statement(int shopId, {String? from, String? to}) =>
      api.getShopLedger(shopId, {if (from != null) 'from': from, if (to != null) 'to': to});

  @override
  Future<List<OutstandingShop>> outstanding(Map<String, dynamic> query) => api.getOutstanding(query);

  @override
  Future<List<Receipt>> receipts(Map<String, dynamic> query) => api.getReceipts(query);

  @override
  Future<int> createReceipt(Map<String, dynamic> body) async =>
      ((await api.createReceipt(body)) as Map)['receipt_id'] as int;

  @override
  Future<Receipt> receipt(int receiptId) => api.getReceipt(receiptId);

  @override
  Future<void> cancelReceipt(int receiptId, String reason) => api.cancelReceipt(receiptId, {'reason': reason});

  @override
  Future<List<CreditNote>> creditNotes(Map<String, dynamic> query) => api.getCreditNotes(query);

  @override
  Future<CreditNote> creditNote(int cnId) => api.getCreditNote(cnId);

  @override
  Future<int> createCreditNote(Map<String, dynamic> body) async =>
      ((await api.createCreditNote(body)) as Map)['cn_id'] as int;

  @override
  Future<void> cancelCreditNote(int cnId, String reason) => api.cancelCreditNote(cnId, {'reason': reason});
}
