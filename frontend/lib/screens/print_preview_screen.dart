import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _paperKey = 'print_paper';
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
  // ponytail: the logo is fetched once per app run; offline before that, no logo.
  static Uint8List? _logo;
  static String? _logoUrl;
  PdfPageFormat? _format;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final settings = ref.read(settingsProvider);
    String? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getString(_paperKey);
    } catch (_) {}
    final url = settings.logoUrl;
    if (settings.printSettings.showLogo && url != null && url != _logoUrl) {
      try {
        final dio = await ref.read(dioProvider.future);
        final res = await dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
        _logo = Uint8List.fromList(res.data!);
        _logoUrl = url;
      } catch (_) {
        // Print without it.
      }
    }
    if (!mounted) return;
    setState(() => _format = _papers[saved] ?? (settings.printSettings.defaultPaper == 'a5' ? PdfPageFormat.a5 : PdfPageFormat.a4));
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
              build: (f) => widget.build(f, _logo),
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
