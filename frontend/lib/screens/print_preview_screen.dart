import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/printer_settings_screen.dart';
import 'package:order_booking_app/services/print/thermal_pdf.dart';
import 'package:order_booking_app/services/print/thermal_printer.dart';
import 'package:order_booking_app/services/whatsapp.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _paperKey = 'print_paper';
const _logoUrlKey = 'print_logo_url';

/// Straight to this device's thermal printer when one is saved and [thermal]
/// is given, else (or when that print fails) the preview.
Future<void> printOrPreview(
  BuildContext context, {
  required String title,
  required String fileName,
  required Future<Uint8List> Function(PdfPageFormat format, Uint8List? logo) build,
  Future<Uint8List> Function(PdfPageFormat roll)? thermal,
  VoidCallback? onPrinted,
  String? shareLink,
  String? whatsappPhone,
  String? whatsappText,
}) async {
  final c = thermal == null ? null : await ThermalPrinter.saved();
  if (c != null) {
    if (context.mounted) _snack(context, 'Printing on ${c.name}…');
    try {
      await ThermalPrinter.printPdf(await thermal!(c.roll), c);
      onPrinted?.call();
      return;
    } catch (e) {
      if (context.mounted) _snack(context, 'Thermal print failed: $e', error: true);
    }
  }
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PrintPreviewScreen(
        title: title,
        fileName: fileName,
        build: build,
        thermal: thermal,
        onPrinted: onPrinted,
        shareLink: shareLink,
        whatsappPhone: whatsappPhone,
        whatsappText: whatsappText,
      ),
    ),
  );
}

void _snack(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? Colors.red : null));
}

/// Preview, print or share a document on A4 or A5 (FEATURE_PLAN Phase 3), and
/// on 58/80 mm rolls when [thermal] is given. The paper starts at this
/// phone's last choice, else the company default.
class PrintPreviewScreen extends ConsumerStatefulWidget {
  final String title;
  final String fileName;
  final Future<Uint8List> Function(PdfPageFormat format, Uint8List? logo) build;
  /// The roll layout (services/print/thermal_pdf.dart); adds the roll papers
  /// and "Thermal print".
  final Future<Uint8List> Function(PdfPageFormat roll)? thermal;
  /// After a print or a share (e.g. records the invoice as printed).
  final VoidCallback? onPrinted;
  /// A public link to send instead of the file (the invoice page).
  final String? shareLink;
  /// Shows "WhatsApp": the shown PDF into this number's chat (services/whatsapp.dart).
  final String? whatsappPhone;
  final String? whatsappText;

  const PrintPreviewScreen({
    super.key,
    required this.title,
    required this.fileName,
    required this.build,
    this.thermal,
    this.onPrinted,
    this.shareLink,
    this.whatsappPhone,
    this.whatsappText,
  });

  @override
  ConsumerState<PrintPreviewScreen> createState() => _PrintPreviewScreenState();
}

class _PrintPreviewScreenState extends ConsumerState<PrintPreviewScreen> {
  // The logo is kept in memory for the run and on disk across runs, so the
  // preview never waits on the network: a missing logo downloads behind it.
  static Uint8List? _logo;
  static String? _logoUrl;
  PdfPageFormat? _format;
  PdfPageFormat? _shown; // the paper picked since, for WhatsApp
  bool _busy = false;

  late final _papers = {
    'A4': PdfPageFormat.a4,
    'A5': PdfPageFormat.a5,
    if (widget.thermal != null) ...{'58 mm': ThermalPdf.roll(58), '80 mm': ThermalPdf.roll(80)},
  };

  // One PDF per paper size, shared by preview, print and share. A new build
  // function (only when the logo arrives) is what makes PdfPreview re-render.
  final _pdfs = <PdfPageFormat, Future<Uint8List>>{};
  late Future<Uint8List> Function(PdfPageFormat) _build = _newBuild();

  Future<Uint8List> Function(PdfPageFormat) _newBuild() {
    _pdfs.clear();
    return (f) {
      final cached = _pdfs[f];
      if (cached != null) return cached;
      final made = ThermalPdf.isRoll(f) ? widget.thermal!(f) : widget.build(f, _logo);
      _pdfs[f] = made;
      made.then<void>((_) {}, onError: (Object _) {
        _pdfs.remove(f); // a failed build is retried
      });
      return made;
    };
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final settings = ref.read(settingsProvider);
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    final saved = prefs?.getString(_paperKey);
    final url = settings.printSettings.showLogo ? settings.logoUrl : null;
    if (url != null && url != _logoUrl) await _logoFromDisk(prefs, url);
    if (!mounted) return;
    setState(() {
      _format = _papers[saved] ?? (settings.printSettings.defaultPaper == 'a5' ? PdfPageFormat.a5 : PdfPageFormat.a4);
      _build = _newBuild();
    });
    if (url != null && url != _logoUrl) _download(prefs, url);
  }

  static Future<File> _logoFile() async => File('${(await getApplicationSupportDirectory()).path}/print_logo');

  static Future<void> _logoFromDisk(SharedPreferences? prefs, String url) async {
    if (prefs?.getString(_logoUrlKey) != url) return;
    try {
      final f = await _logoFile();
      if (await f.exists()) {
        _logo = await f.readAsBytes();
        _logoUrl = url;
      }
    } catch (_) {}
  }

  Future<void> _download(SharedPreferences? prefs, String url) async {
    try {
      final dio = await ref.read(dioProvider.future);
      final res = await dio.get<List<int>>(url,
          options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 10)));
      final bytes = Uint8List.fromList(res.data!);
      _logo = bytes;
      _logoUrl = url;
      if (mounted) setState(() => _build = _newBuild());
      await (await _logoFile()).writeAsBytes(bytes, flush: true);
      await prefs?.setString(_logoUrlKey, url);
    } catch (_) {
      // Print without it.
    }
  }

  void _remember(PdfPageFormat f) {
    _shown = f;
    final name = _papers.entries.firstWhere((e) => e.value == f, orElse: () => _papers.entries.first).key;
    SharedPreferences.getInstance().then((p) => p.setString(_paperKey, name), onError: (_) => false);
  }

  Future<void> _job(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$e'),
          backgroundColor: Colors.red,
          action: widget.thermal == null ? null : SnackBarAction(label: 'Printer', textColor: Colors.white, onPressed: _settings),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()));

  /// On the saved printer (set one up first when there is none), on its roll.
  Future<void> _thermalPrint() => _job(() async {
        var c = await ThermalPrinter.saved();
        if (c == null) {
          await _settings();
          c = await ThermalPrinter.saved();
          if (c == null) return;
        }
        await ThermalPrinter.printPdf(await _build(c.roll), c);
        widget.onPrinted?.call();
        if (mounted) _snack(context, 'Printed on ${c.name}');
      });

  Future<void> _whatsApp() => _job(() async {
        final sent = await sendPdfToWhatsApp(
          pdf: await _build(_shown ?? _format!),
          fileName: widget.fileName,
          phone: widget.whatsappPhone,
          text: widget.whatsappText ?? widget.title,
          link: widget.shareLink,
        );
        if (sent) {
          widget.onPrinted?.call();
        } else if (mounted) {
          _snack(context, 'WhatsApp could not be opened', error: true);
        }
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
        actions: [
          if (widget.thermal != null)
            IconButton(tooltip: 'Thermal print', icon: const Icon(Icons.receipt_long), onPressed: _busy ? null : _thermalPrint),
          if (widget.whatsappPhone != null)
            IconButton(tooltip: 'WhatsApp', icon: const Icon(Icons.send), onPressed: _busy || _format == null ? null : _whatsApp),
          if (widget.shareLink != null)
            IconButton(
              tooltip: 'Share link',
              icon: const Icon(Icons.link),
              onPressed: () {
                SharePlus.instance.share(ShareParams(text: '${widget.title}: ${widget.shareLink}'));
                widget.onPrinted?.call();
              },
            ),
        ],
      ),
      body: _format == null
          ? const Center(child: CircularProgressIndicator())
          : PdfPreview(
              build: _build,
              initialPageFormat: _format,
              pageFormats: _papers,
              canChangeOrientation: false,
              canDebug: false,
              pdfFileName: widget.fileName,
              onPageFormatChanged: _remember,
              onPrinted: (_) => widget.onPrinted?.call(),
              onShared: (_) => widget.onPrinted?.call(),
            ),
    );
  }
}
