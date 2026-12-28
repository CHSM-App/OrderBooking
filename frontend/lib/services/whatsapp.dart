import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

const _channel = MethodChannel('retailpulse/native');

/// The shop's WhatsApp number as WhatsApp wants it ("91" + 10 digits):
/// [whatsappNo], else [mobileNo]; null when neither is an Indian mobile.
String? whatsappPhone(String? whatsappNo, String? mobileNo) {
  for (final raw in [whatsappNo, mobileNo]) {
    var d = (raw ?? '').replaceAll(RegExp(r'\D'), '');
    if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    if (RegExp(r'^[6-9]\d{9}$').hasMatch(d)) return '91$d';
  }
  return null;
}

/// wa.me with the message (and the public link, when there is one); no
/// [phone] opens WhatsApp's chat picker. %20, not +, for spaces.
Uri whatsappUrl(String? phone, String text, {String? link}) =>
    Uri.parse('https://wa.me/${phone ?? ''}?text=${Uri.encodeComponent(link == null ? text : '$text\n$link')}');

/// Sends [pdf] into the shop's chat. On Android the file itself goes in (into
/// the chat picker when WhatsApp ignores the number); elsewhere, or without
/// WhatsApp installed, wa.me opens with [text] and [link]. False when nothing opened.
Future<bool> sendPdfToWhatsApp({
  required Uint8List pdf,
  required String fileName,
  String? phone,
  String text = '',
  String? link,
}) async {
  if (Platform.isAndroid) {
    try {
      // The cache dir is what the app's FileProvider shares (res/xml/file_paths.xml).
      final file = File('${(await getTemporaryDirectory()).path}/$fileName');
      await file.writeAsBytes(pdf, flush: true);
      if (await _channel.invokeMethod<bool>('sendPdf', {'path': file.path, 'phone': phone, 'text': text.isEmpty ? null : text}) == true) return true;
    } on PlatformException {
      // Fall through to the link.
    }
  }
  try {
    return await launchUrl(whatsappUrl(phone, text, link: link), mode: LaunchMode.externalApplication);
  } on PlatformException {
    return false;
  }
}
