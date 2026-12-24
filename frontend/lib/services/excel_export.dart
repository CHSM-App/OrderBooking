import 'dart:io';

import 'package:excel/excel.dart' as xl;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Builds an .xlsx with one sheet per entry (first row = headers) and opens the
/// share sheet (WhatsApp, mail, Drive...). Reports and GST returns (Phase 6).
Future<void> shareExcel(String fileName, Map<String, List<List<Object?>>> sheets) async {
  final excel = xl.Excel.createExcel();
  final first = excel.getDefaultSheet() ?? 'Sheet1';
  var renamed = false;
  for (final entry in sheets.entries) {
    final name = entry.key.length > 31 ? entry.key.substring(0, 31) : entry.key;
    if (!renamed) {
      excel.rename(first, name);
      renamed = true;
    }
    final sheet = excel[name];
    for (final row in entry.value) {
      sheet.appendRow([for (final c in row) c ?? '']);
    }
  }
  excel.setDefaultSheet(sheets.keys.first.length > 31 ? sheets.keys.first.substring(0, 31) : sheets.keys.first);
  final bytes = excel.encode();
  if (bytes == null) throw StateError('Could not build the Excel file');
  final file = File(p.join((await getTemporaryDirectory()).path, fileName));
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(
    files: [XFile(file.path, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
    subject: fileName,
  ));
}

/// The rows of a list of maps: headers from [columns] (key -> title).
List<List<Object?>> tableOf(List<dynamic> rows, Map<String, String> columns) => [
      columns.values.toList(),
      for (final r in rows) [for (final k in columns.keys) (r as Map)[k]],
    ];
