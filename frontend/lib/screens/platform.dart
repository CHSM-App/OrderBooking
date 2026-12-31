import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// Platform pieces (FEATURE_PLAN Phase 7): the update gate, terms acceptance,
// the inbox, the live admin feed and account deletion.

const _kOrange = Color(0xFFE8720C);

/// True when version [a] is older than [b] ("1.0.3" < "1.0.10"); a missing [b] never is.
bool isOlder(String a, String? b) {
  if (b == null || b.isEmpty) return false;
  final x = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  final y = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p < q;
  }
  return false;
}

const _kPushedUpdate = 'pushed_update';
const _kPlayStore = 'https://play.google.com/store/apps/details?id=com.vengurlatech.retail_pulse';

/// An update push from the Firebase console (custom data: type = app_update,
/// mode = force | optional, version, store_url?), kept on the phone so a
/// forced one blocks on every open until the app is updated.
Future<void> rememberUpdatePush(Map<String, dynamic> data) async {
  final version = data['version'] as String?;
  if (data['type'] != 'app_update' || !isOlder(appVersion, version)) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPushedUpdate);
    final prev = raw == null ? null : jsonDecode(raw) as Map;
    // An optional push for a later version keeps a forced one this phone still lacks.
    final stillForced = prev?['mode'] == 'force' && isOlder(appVersion, prev?['version'] as String?);
    await prefs.setString(_kPushedUpdate, jsonEncode({
      'mode': stillForced ? 'force' : data['mode'],
      'version': version,
      'store_url': data['store_url'],
    }));
  } catch (_) {}
}

/// What the dialog shows: forced (no way out) or not, the newest version, the
/// store link. From the server's gate ([server]: GET /api/app/version) and the
/// last update push ([pushed]); null when [current] is up to date.
({bool forced, String? latest, String storeUrl})? updateNeed(String current, Map server, Map? pushed) {
  final pv = pushed?['version'] as String?;
  final forced = isOlder(current, server['minVersion'] as String?) ||
      (pushed?['mode'] == 'force' && isOlder(current, pv));
  final serverLatest = server['latestVersion'] as String?;
  final latest = isOlder(serverLatest ?? '', pv) ? pv : serverLatest;
  if (!forced && !isOlder(current, latest)) return null;
  // Never a forced dialog without a way to the store.
  final store = (server['storeUrl'] ?? pushed?['store_url']) as String?;
  return (forced: forced, latest: latest, storeUrl: (store == null || store.isEmpty) ? _kPlayStore : store);
}

bool _updateDialogOpen = false;

/// Asks GET /api/app/version (public) and reads the last update push. Below a
/// minimum (or a forced push's version): a dialog that only leads to the store.
/// Below the latest: a dismissible one. Offline: the push alone.
Future<void> checkForUpdate(BuildContext context) async {
  if (_updateDialogOpen) return; // the splash check and a push at once
  Map<String, dynamic> v = const {};
  try {
    final res = await Dio(BaseOptions(baseUrl: baseUrl, connectTimeout: const Duration(seconds: 8)))
        .get<Map<String, dynamic>>('api/app/version');
    v = res.data ?? const {};
  } catch (_) {}
  Map? pushed;
  try {
    final raw = (await SharedPreferences.getInstance()).getString(_kPushedUpdate);
    if (raw != null) pushed = jsonDecode(raw) as Map;
  } catch (_) {}
  final need = updateNeed(appVersion, v, pushed);
  if (need == null || !context.mounted || _updateDialogOpen) return;
  final forced = need.forced;
  _updateDialogOpen = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: !forced,
      builder: (d) => PopScope(
        canPop: !forced,
        child: AlertDialog(
          title: Text(forced ? 'Update required' : 'Update available'),
          content: Text(forced
              ? 'This version ($appVersion) is no longer supported. Please update to continue.'
              : 'A newer version (${need.latest}) is available.'),
          actions: [
            if (!forced) TextButton(onPressed: () => Navigator.pop(d), child: const Text('Later')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _kOrange),
              onPressed: () => launchUrl(Uri.parse(need.storeUrl), mode: LaunchMode.externalApplication),
              child: const Text('Update'),
            ),
          ],
        ),
      ),
    );
  } finally {
    _updateDialogOpen = false;
  }
}

/// After sign-in: until the current terms version is accepted, a screen that
/// can only be left by accepting. Offline: checked again next time.
Future<void> ensureTermsAccepted(BuildContext context, WidgetRef ref) async {
  Map terms;
  try {
    terms = (await ref.read(apiServiceProvider).getTerms()) as Map;
  } catch (_) {
    return;
  }
  if (terms['accepted'] == true || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => _TermsScreen(url: terms['url'] as String?)));
}

class _TermsScreen extends ConsumerStatefulWidget {
  final String? url;
  const _TermsScreen({this.url});

  @override
  ConsumerState<_TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends ConsumerState<_TermsScreen> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: const Text('Terms of use'), automaticallyImplyLeading: false, backgroundColor: _kOrange, foregroundColor: Colors.white),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Our terms of use and privacy policy have been updated. Please read and accept them to keep using RetailPulse.',
                style: TextStyle(fontSize: 15)),
            const SizedBox(height: 12),
            if (widget.url != null)
              TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(widget.url!), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Read the terms and privacy policy'),
              ),
            const Spacer(),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _kOrange, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: _saving
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      try {
                        await ref.read(apiServiceProvider).acceptTerms({});
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e))));
                      } finally {
                        if (mounted) setState(() => _saving = false);
                      }
                    },
              child: Text(_saving ? 'Saving…' : 'I accept'),
            ),
          ]),
        ),
      ),
    );
  }
}

// ── Live feed ────────────────────────────────────────────────────────────────

/// The admin's live feed (GET /api/events, Server-Sent Events): emits
/// { type, ... } as the server sends them and reconnects after a drop.
/// Cancelling the subscription closes the connection and stops reconnecting.
Stream<Map<String, dynamic>> liveEvents(Dio dio) {
  final cancel = CancelToken();
  var stopped = false;
  late final StreamController<Map<String, dynamic>> out;
  Future<void> run() async {
    var wait = const Duration(seconds: 2);
    while (!stopped) {
      try {
        // The server sends a keep-alive comment every 25 s.
        final res = await dio.get<ResponseBody>('api/events',
            cancelToken: cancel,
            options: Options(responseType: ResponseType.stream, receiveTimeout: const Duration(seconds: 70)));
        wait = const Duration(seconds: 2);
        final lines = res.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
        await for (final line in lines) {
          if (stopped) break;
          if (!line.startsWith('data: ')) continue;
          try {
            out.add(Map<String, dynamic>.from(jsonDecode(line.substring(6)) as Map));
          } catch (_) {}
        }
      } catch (_) {
        // Offline or the server restarted: try again, backing off to a minute.
      }
      if (stopped) break;
      await Future<void>.delayed(wait);
      if (wait < const Duration(minutes: 1)) wait *= 2;
    }
  }

  out = StreamController(onListen: run, onCancel: () {
    stopped = true;
    cancel.cancel();
  });
  return out.stream;
}

// ── Inbox ────────────────────────────────────────────────────────────────────

/// Unread notifications, for the bell's badge.
final unreadProvider = StateProvider<int>((ref) => 0);

Future<void> refreshUnread(WidgetRef ref) async {
  try {
    final rows = (await ref.read(apiServiceProvider).getNotifications({'unread': 1})) as List;
    ref.read(unreadProvider.notifier).state = rows.length;
  } catch (_) {}
}

/// The app bar's bell with the unread count.
class InboxBell extends ConsumerWidget {
  final VoidCallback onTap;
  const InboxBell({super.key, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(unreadProvider);
    return IconButton(
      tooltip: 'Notifications',
      onPressed: onTap,
      icon: Badge(
        isLabelVisible: n > 0,
        label: Text(n > 99 ? '99+' : '$n'),
        child: const Icon(Icons.notifications_none_rounded, size: 26, color: Colors.white),
      ),
    );
  }
}

/// The app bar's payment QR; shows once the company has a UPI ID.
class UpiQrButton extends ConsumerWidget {
  const UpiQrButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final co = ref.watch(settingsProvider);
    if ((co.upiId ?? '').isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Payment QR',
      icon: const Icon(Icons.qr_code_2_rounded, size: 26, color: Colors.white),
      onPressed: () => showUpiQr(context, co),
    );
  }
}

/// The company's UPI QR in a sheet, to scan, share or save; with [amount] the
/// payer's app opens with it filled in.
Future<void> showUpiQr(BuildContext context, CompanySettings co, {double? amount}) =>
    showModalBottomSheet(context: context, builder: (_) => _UpiQrSheet(co, amount));

class _UpiQrSheet extends StatefulWidget {
  final CompanySettings co;
  final double? amount;
  const _UpiQrSheet(this.co, this.amount);

  @override
  State<_UpiQrSheet> createState() => _UpiQrSheetState();
}

class _UpiQrSheetState extends State<_UpiQrSheet> {
  late final Future<Uint8List> _png = InvoicePdf.upiQrPng(widget.co, amount: widget.amount);

  Future<void> _share() async {
    final file = File(p.join((await getTemporaryDirectory()).path, 'upi-qr.png'));
    await file.writeAsBytes(await _png, flush: true);
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'image/png')],
      text: 'Pay ${widget.co.companyName ?? ''}'
          '${widget.amount == null ? '' : ' ₹${widget.amount!.toStringAsFixed(2)}'} by UPI: ${widget.co.upiId}',
    ));
  }

  Future<void> _download() async {
    final png = await _png;
    final path = await FilePicker.platform.saveFile(fileName: 'upi-qr.png', type: FileType.image, bytes: png);
    if (path == null) return;
    // Mobile writes the bytes itself; desktop only picks the path.
    if (!File(path).existsSync()) await File(path).writeAsBytes(png);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('QR saved')));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FutureBuilder<Uint8List>(
            future: _png,
            builder: (_, snap) => Column(mainAxisSize: MainAxisSize.min, children: [
              if (snap.hasError)
                const Padding(padding: EdgeInsets.all(32), child: Text('Could not make the QR'))
              else if (!snap.hasData)
                const Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator())
              else
                ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360), child: Image.memory(snap.data!)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: snap.hasData ? _download : null,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Download'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: _kOrange),
                    onPressed: snap.hasData ? _share : null,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Share'),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      );
}

/// The SO's and ASM's inbox page.
class InboxPage extends StatelessWidget {
  const InboxPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.grey[50],
        appBar: AppBar(title: const Text('Notifications'), backgroundColor: _kOrange, foregroundColor: Colors.white),
        body: const InboxList(),
      );
}

const _icons = {
  'order.new': Icons.shopping_bag_outlined,
  'order.delivered': Icons.local_shipping_outlined,
  'invoice.created': Icons.receipt_long_outlined,
  'invoice.van': Icons.receipt_long_outlined,
  'receipt.new': Icons.payments_outlined,
  'stock.low': Icons.warning_amber_rounded,
  'attendance.missing': Icons.person_off_outlined,
  'portal.order': Icons.storefront_outlined,
  'order.portal': Icons.storefront_outlined,
  'order.approval': Icons.approval_outlined,
  'order.approved': Icons.check_circle_outline,
  'order.rejected': Icons.block,
  'dispatch.new': Icons.local_shipping_outlined,
  'dispatch.refused': Icons.assignment_return_outlined,
};

/// The signed-in user's notifications; opening the list marks them read.
class InboxList extends ConsumerStatefulWidget {
  /// Shown above the list (the admin's stock alerts).
  final List<Widget> header;
  const InboxList({super.key, this.header = const []});

  @override
  ConsumerState<InboxList> createState() => _InboxListState();
}

class _InboxListState extends ConsumerState<InboxList> {
  late Future<List<dynamic>> _rows = _load();

  Future<List<dynamic>> _load() async {
    final rows = (await ref.read(apiServiceProvider).getNotifications({})) as List;
    if (rows.any((r) => r['read_at'] == null)) {
      ref.read(apiServiceProvider).readNotifications({}).then((_) {
        if (mounted) ref.read(unreadProvider.notifier).state = 0;
      }, onError: (_) {});
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => setState(() { _rows = _load(); }),
      child: FutureBuilder<List<dynamic>>(
        future: _rows,
        builder: (_, snap) {
          final rows = snap.data ?? const [];
          return ListView(padding: const EdgeInsets.all(12), children: [
            ...widget.header,
            if (snap.hasError) Padding(padding: const EdgeInsets.all(24), child: Text(errorMessage(snap.error!))),
            if (snap.connectionState == ConnectionState.waiting) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (snap.hasData && rows.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No notifications'))),
            for (final n in rows.cast<Map>())
              Card(
                color: n['read_at'] == null ? const Color(0xFFFFF7ED) : null,
                child: ListTile(
                  leading: Icon(_icons[n['type']] ?? Icons.notifications_outlined, color: _kOrange),
                  title: Text('${n['title']}', style: TextStyle(fontWeight: n['read_at'] == null ? FontWeight.w700 : FontWeight.w500)),
                  subtitle: n['body'] == null ? null : Text('${n['body']}'),
                  trailing: Text(timeAgo('${n['created_at']}'), style: const TextStyle(fontSize: 11, color: Colors.black45)),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// "now", "5m", "3h", "2d"; '' for a missing or bad time.
String timeAgo(String? iso) {
  final t = iso == null ? null : DateTime.tryParse(iso);
  if (t == null) return '';
  final d = DateTime.now().toUtc().difference(t.toUtc());
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  return '${d.inDays}d';
}

/// The employee list's "Seen 3h ago · v1.0.3"; '' before the app first reported.
String lastSeen(String? at, String? version) {
  final ago = timeAgo(at);
  return [
    if (ago.isNotEmpty) ago == 'now' ? 'Seen just now' : 'Seen $ago ago',
    if (version != null && version.isNotEmpty) 'v$version',
  ].join(' · ');
}

// ── Account deletion (owner) ─────────────────────────────────────────────────

class AccountDeletionScreen extends ConsumerStatefulWidget {
  const AccountDeletionScreen({super.key});

  @override
  ConsumerState<AccountDeletionScreen> createState() => _AccountDeletionScreenState();
}

class _AccountDeletionScreenState extends ConsumerState<AccountDeletionScreen> {
  late Future<dynamic> _req = ref.read(apiServiceProvider).getDeletionRequest();
  final _reason = TextEditingController();
  final _confirm = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _run(Future<dynamic> Function() call, String done) async {
    try {
      await call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      setState(() { _req = ref.read(apiServiceProvider).getDeletionRequest(); });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiServiceProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Delete account'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: FutureBuilder<dynamic>(
        future: _req,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
          if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          final r = snap.data as Map?;
          final pending = r != null && r['status'] == 'pending';
          return ListView(padding: const EdgeInsets.all(20), children: [
            if (pending) ...[
              Text('Your company account will be deleted on ${'${r['scheduled_for']}'.substring(0, 10)}.',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text('Until then everything keeps working. Cancel if you changed your mind.'),
              const SizedBox(height: 20),
              FilledButton(onPressed: () => _run(() => api.cancelDeletion({}), 'Deletion cancelled'), child: const Text('Cancel the deletion')),
            ] else ...[
              const Text('Deleting the account removes your company, its staff, shops, orders and invoices after 30 days. '
                  'Export anything you need to keep (reports, GST returns) first.', style: TextStyle(fontSize: 15)),
              const SizedBox(height: 16),
              TextField(controller: _reason, maxLength: 500, decoration: const InputDecoration(labelText: 'Why are you leaving? (optional)', border: OutlineInputBorder())),
              TextField(controller: _confirm, decoration: const InputDecoration(labelText: 'Type DELETE to confirm', border: OutlineInputBorder())),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => _run(() => api.requestDeletion({'confirm': _confirm.text.trim(), 'reason': _reason.text.trim()}), 'Deletion requested'),
                child: const Text('Delete my account'),
              ),
            ],
          ]);
        },
      ),
    );
  }
}
