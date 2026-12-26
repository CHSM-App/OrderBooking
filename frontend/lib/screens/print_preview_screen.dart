import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _paperKey = 'print_paper';
const _logoUrlKey = 'print_logo_url';
const _papers = {'A4': PdfPageFormat.a4, 'A5': PdfPageFormat.a5};

/// Preview, print or share a document on A4 or A5 (FEATURE_PLAN Phase 3).
/// The paper starts at this phone's last choice, else the company default.
class PrintPreviewScreen extends ConsumerStatefulWidget {
  final String title;
  final String fileName;
  final Future<Uint8List> Function(PdfPageFormat format, Uint8List? logo) build;
  /// After a print or a share (e.g. records the invoice as printed).
  final VoidCallback? onPrinted;
  /// A public link to send instead of the file (the invoice page).
  final String? shareLink;

  const PrintPreviewScreen({
    super.key,
    required this.title,
    required this.fileName,
    required this.build,
    this.onPrinted,
    this.shareLink,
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

  // One PDF per paper size, shared by preview, print and share. A new build
  // function (only when the logo arrives) is what makes PdfPreview re-render.
  final _pdfs = <PdfPageFormat, Future<Uint8List>>{};
  late Future<Uint8List> Function(PdfPageFormat) _build = _newBuild();

  Future<Uint8List> Function(PdfPageFormat) _newBuild() {
    _pdfs.clear();
    return (f) {
      final cached = _pdfs[f];
      if (cached != null) return cached;
      final made = widget.build(f, _logo);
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
    final name = _papers.entries.firstWhere((e) => e.value == f, orElse: () => _papers.entries.first).key;
    SharedPreferences.getInstance().then((p) => p.setString(_paperKey, name), onError: (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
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
