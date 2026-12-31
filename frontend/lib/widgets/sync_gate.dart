import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:order_booking_app/presentation/controllers/sync_controller.dart';

const _names = {
  'shops': ('shop', 'shops'),
  'visits': ('visit', 'visits'),
  'orders': ('order', 'orders'),
  'deliveries': ('delivery', 'deliveries'),
  'bills': ('bill or payment', 'bills and payments'),
};

/// "2 orders, 1 shop" for [AppDatabase.pendingSync] counts.
String pendingSummary(Map<String, int> pending) =>
    [for (final e in pending.entries) '${e.value} ${e.value == 1 ? _names[e.key]!.$1 : _names[e.key]!.$2}'].join(', ');

/// Before checkout or logout: syncs, then true when nothing is left to send.
/// Otherwise a dialog says what waits (and why the server refused any), with
/// Sync now; [action] ("check out", "log out") is refused until it is empty,
/// so nothing taken offline is lost.
Future<bool> syncedBefore(BuildContext context, WidgetRef ref, String action) async {
  await ref.read(syncAllProvider)();
  var pending = await AppDatabase.pendingSync();
  if (pending.isEmpty || !context.mounted) return pending.isEmpty;
  var errors = await AppDatabase.syncErrors();
  if (!context.mounted) return false;
  var syncing = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: const Text('Not synced yet'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${pendingSummary(pending)} on this phone not sent yet. Connect to the internet and sync before you $action.'),
            for (final e in errors) ...[
              const SizedBox(height: 8),
              Text(e, style: const TextStyle(fontSize: 12, color: Colors.red)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: syncing ? null : () => Navigator.pop(c, false), child: const Text('Close')),
          FilledButton.icon(
            onPressed: syncing
                ? null
                : () async {
                    setState(() => syncing = true);
                    await ref.read(syncAllProvider)();
                    pending = await AppDatabase.pendingSync();
                    errors = await AppDatabase.syncErrors();
                    if (!c.mounted) return;
                    if (pending.isEmpty) return Navigator.pop(c, true);
                    setState(() => syncing = false);
                  },
            icon: syncing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.sync, size: 18),
            label: Text(syncing ? 'Syncing…' : 'Sync now'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}
