import 'dart:convert';

import 'package:order_booking_app/data/DB/app_database.dart';

/// A document printed on this phone (a van-sale invoice, a receipt or a
/// credit note), waiting to sync.
class QueuedInvoice {
  /// invoice | receipt | credit_note
  final String kind;
  final String localId;
  /// The document's number from this phone's series.
  final String invoiceNo;
  final String? shopName;
  final String invoiceDate;
  final double total;
  final Map<String, dynamic> payload;
  /// pending | synced | attention (the server refused it: see [error]).
  final String status;
  final String? error;

  const QueuedInvoice({
    this.kind = 'invoice',
    required this.localId,
    required this.invoiceNo,
    this.shopName,
    required this.invoiceDate,
    required this.total,
    required this.payload,
    required this.status,
    this.error,
  });
}

class OfflineInvoiceDao {
  Future<void> insert(QueuedInvoice i) async {
    final db = await AppDatabase.database;
    await db.insert('offline_invoices', {
      'kind': i.kind,
      'local_id': i.localId,
      'invoice_no': i.invoiceNo,
      'shop_name': i.shopName,
      'invoice_date': i.invoiceDate,
      'total': i.total,
      'payload': jsonEncode(i.payload),
      'status': 'pending',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  /// Invoices before receipts and credit notes (a receipt may pay an invoice,
  /// a return is against one), then oldest first, so numbers arrive in order.
  Future<List<QueuedInvoice>> byStatus(String status) async {
    final db = await AppDatabase.database;
    final rows = await db.query('offline_invoices',
        where: 'status = ?',
        whereArgs: [status],
        orderBy: "CASE kind WHEN 'invoice' THEN 0 WHEN 'receipt' THEN 1 ELSE 2 END, id");
    return [
      for (final r in rows)
        QueuedInvoice(
          kind: r['kind'] as String? ?? 'invoice',
          localId: r['local_id'] as String,
          invoiceNo: r['invoice_no'] as String,
          shopName: r['shop_name'] as String?,
          invoiceDate: r['invoice_date'] as String,
          total: (r['total'] as num?)?.toDouble() ?? 0,
          payload: jsonDecode(r['payload'] as String) as Map<String, dynamic>,
          status: r['status'] as String,
          error: r['error'] as String?,
        ),
    ];
  }

  Future<void> markSynced(String localId, int serverId) async {
    final db = await AppDatabase.database;
    await db.update('offline_invoices', {'status': 'synced', 'server_invoice_id': serverId, 'error': null},
        where: 'local_id = ?', whereArgs: [localId]);
  }

  Future<void> markAttention(String localId, String error) async {
    final db = await AppDatabase.database;
    await db.update('offline_invoices', {'status': 'attention', 'error': error},
        where: 'local_id = ?', whereArgs: [localId]);
  }

  Future<void> requeue(String localId) async {
    final db = await AppDatabase.database;
    await db.update('offline_invoices', {'status': 'pending', 'error': null}, where: 'local_id = ?', whereArgs: [localId]);
  }

  Future<void> delete(String localId) async {
    final db = await AppDatabase.database;
    await db.delete('offline_invoices', where: 'local_id = ?', whereArgs: [localId]);
  }

  /// Synced ones older than a week are only noise on the phone.
  Future<void> purgeOldSynced() async {
    final db = await AppDatabase.database;
    final cutoff = DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
    await db.delete('offline_invoices', where: 'status = ? AND created_at < ?', whereArgs: ['synced', cutoff]);
  }
}
