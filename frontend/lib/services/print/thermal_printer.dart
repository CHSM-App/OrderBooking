import 'dart:async';
import 'dart:convert';
import 'dart:ffi'
    show IntPtr, Uint8, Uint32, nullptr, AllocatorAlloc, AbiSpecificIntegerPointer, Uint8Pointer, Uint32Pointer, StructPointer;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show using, StringUtf16Pointer;
import 'package:flutter/services.dart';
import 'package:order_booking_app/services/print/thermal_pdf.dart';
import 'package:pdf/pdf.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win32/win32.dart' as win
    show OpenPrinter, StartDocPrinter, WritePrinter, EndDocPrinter, ClosePrinter, DOC_INFO_1;

/// Bluetooth classic (Android), LAN (host:9100) or USB (Windows spooler,
/// Android OTG).
enum PrinterLink { bluetooth, lan, usb }

/// This device's thermal printer (SharedPreferences 'thermal_printer').
/// [address]: the Bluetooth MAC, "host:port", the Windows printer name, or
/// "vendorId:productId" for Android USB.
class ThermalPrinterConfig {
  final PrinterLink link;
  final String name;
  final String address;
  final int paperMm;

  const ThermalPrinterConfig({required this.link, required this.name, required this.address, this.paperMm = 80});

  /// Dots across the head at 203 dpi.
  int get dots => paperMm == 58 ? 384 : 576;
  PdfPageFormat get roll => ThermalPdf.roll(paperMm);

  ThermalPrinterConfig withPaper(int mm) => ThermalPrinterConfig(link: link, name: name, address: address, paperMm: mm);

  Map<String, dynamic> toJson() => {'link': link.name, 'name': name, 'address': address, 'paper_mm': paperMm};

  factory ThermalPrinterConfig.fromJson(Map<String, dynamic> j) => ThermalPrinterConfig(
        link: PrinterLink.values.byName(j['link'] as String),
        name: j['name'] as String? ?? '',
        address: j['address'] as String,
        paperMm: j['paper_mm'] as int? ?? 80,
      );
}

class ThermalPrintException implements Exception {
  final String message;
  const ThermalPrintException(this.message);
  @override
  String toString() => message;
}

/// ESC/POS raster printing, ported from Billing Software (raster_lab.dart,
/// printer_service_native.dart). Never sends ESC @: some printers reset and
/// drop what they had buffered.
class ThermalPrinter {
  static const _key = 'thermal_printer';
  static const _channel = MethodChannel('retailpulse/native');

  static Future<ThermalPrinterConfig?> saved() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_key);
      return s == null ? null : ThermalPrinterConfig.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Null forgets the printer.
  static Future<void> save(ThermalPrinterConfig? c) async {
    final p = await SharedPreferences.getInstance();
    c == null ? await p.remove(_key) : await p.setString(_key, jsonEncode(c.toJson()));
  }

  /// The links this platform can print over.
  static List<PrinterLink> get links => [
        if (Platform.isAndroid) PrinterLink.bluetooth,
        PrinterLink.lan,
        if (Platform.isAndroid || Platform.isWindows) PrinterLink.usb,
      ];

  /// Printers to pick from: paired Bluetooth devices, attached USB printers
  /// (Android) or installed printers (Windows). LAN has none to list.
  static Future<List<ThermalPrinterConfig>> available(PrinterLink link, {required int paperMm}) async {
    switch (link) {
      case PrinterLink.bluetooth:
        await _bluetoothReady();
        return [
          for (final d in await PrintBluetoothThermal.pairedBluetooths)
            ThermalPrinterConfig(link: link, name: d.name, address: d.macAdress, paperMm: paperMm),
        ];
      case PrinterLink.usb when Platform.isWindows:
        return [
          for (final p in await Printing.listPrinters())
            ThermalPrinterConfig(link: link, name: p.name, address: p.name, paperMm: paperMm),
        ];
      case PrinterLink.usb:
        final found = await _channel.invokeListMethod<Map>('usbPrinters') ?? const [];
        return [
          for (final d in found)
            ThermalPrinterConfig(link: link, name: d['name'] as String, address: d['address'] as String, paperMm: paperMm),
        ];
      case PrinterLink.lan:
        return const [];
    }
  }

  /// Rasters [pdf] (a ThermalPdf roll: one page) at 203 dpi and prints it on [c].
  static Future<void> printPdf(Uint8List pdf, ThermalPrinterConfig c) async {
    final page = await Printing.raster(pdf, dpi: 203).first;
    await _send(escPos(page.pixels, page.width, page.height, dots: c.dots), c);
  }

  /// RGBA pixels → GS v 0 raster bands of 256 rows (small clone buffers
  /// overrun on one big block), then a feed and a cut. Pixels are laid over
  /// white (raster output is transparent) and darker than [threshold] print.
  /// The image is padded with white, or clipped, to exactly [dots] wide (a
  /// multiple of 8, or rows shear).
  static Uint8List escPos(Uint8List rgba, int width, int height, {required int dots, int threshold = 128}) {
    final bytesPerRow = dots >> 3;
    final packed = Uint8List(bytesPerRow * height);
    final w = width < dots ? width : dots;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < w; x++) {
        final o = (y * width + x) * 4;
        final a = rgba[o + 3], inv = 255 - a;
        final r = (rgba[o] * a + 255 * inv) ~/ 255;
        final g = (rgba[o + 1] * a + 255 * inv) ~/ 255;
        final b = (rgba[o + 2] * a + 255 * inv) ~/ 255;
        if ((0.299 * r + 0.587 * g + 0.114 * b).round() < threshold) packed[y * bytesPerRow + (x >> 3)] |= 0x80 >> (x & 7);
      }
    }
    final out = BytesBuilder(copy: false);
    for (var y0 = 0; y0 < height; y0 += 256) {
      final bh = y0 + 256 > height ? height - y0 : 256;
      out.add([0x1D, 0x76, 0x30, 0x00, bytesPerRow & 0xFF, bytesPerRow >> 8, bh & 0xFF, bh >> 8]);
      out.add(Uint8List.sublistView(packed, y0 * bytesPerRow, (y0 + bh) * bytesPerRow));
    }
    // The bill's end out past the tear bar: 4 lines, then ESC J n (n dots, 8 a
    // mm), about 35 mm in all. Then GS V 65 n: feed to the blade and cut;
    // printers without one ignore it.
    out.add(const [0x0A, 0x0A, 0x0A, 0x0A, 0x1B, 0x4A, tailFeedDots, 0x1D, 0x56, 0x41, 0x10]);
    return out.toBytes();
  }

  /// Paper fed after the bill (ESC J, max 255), on top of 4 line feeds.
  // ponytail: one length for every printer; make it a printer setting if a model tears too short or wastes paper.
  static const tailFeedDots = 160;

  static Future<void> _send(Uint8List bytes, ThermalPrinterConfig c) async {
    switch (c.link) {
      case PrinterLink.bluetooth:
        await _bluetooth(c.address, bytes);
      case PrinterLink.lan:
        await _network(c.address, bytes);
      case PrinterLink.usb when Platform.isWindows:
        _writeRawWin32(c.address, bytes);
      case PrinterLink.usb:
        try {
          await _channel.invokeMethod('usbPrint', {'address': c.address, 'bytes': bytes});
        } on PlatformException catch (e) {
          throw ThermalPrintException(e.message ?? 'USB print failed');
        }
    }
  }

  // Android 12+ "Nearby devices": connect, and scan too. The plugin cancels
  // discovery before every connect, which throws without the scan permission,
  // and it swallows that and just reports "not connected". (Both are granted
  // by default below Android 12.)
  static Future<void> _bluetoothReady() async {
    if (Platform.isAndroid) {
      final s = await [Permission.bluetoothConnect, Permission.bluetoothScan].request();
      if (s.values.any((p) => !p.isGranted)) {
        if (s.values.any((p) => p.isPermanentlyDenied)) await openAppSettings();
        throw const ThermalPrintException('Allow "Nearby devices" for this app, then try again');
      }
    }
    if (!await PrintBluetoothThermal.bluetoothEnabled) throw const ThermalPrintException('Bluetooth is turned off');
  }

  static Future<void> _bluetooth(String mac, Uint8List bytes) async {
    await _bluetoothReady();
    if (await PrintBluetoothThermal.connectionStatus) {
      await PrintBluetoothThermal.disconnect;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!await PrintBluetoothThermal.connect(macPrinterAddress: mac)) {
      throw const ThermalPrintException(
          'Could not connect to the printer. Check it is on, paired in the phone\'s Bluetooth settings, and not connected to another phone.');
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    // One write, as Billing Software sends a bill: the plugin puts a "\n" in
    // front of every writeBytes call, so writing in pieces slipped a byte into
    // the raster every piece and shifted the rest of the image (stripes). It
    // splits the job into 16 KB writes itself. A plain List<int>, not a
    // Uint8List: the plugin casts to a Java List.
    if (!await PrintBluetoothThermal.writeBytes(List<int>.from(bytes))) {
      throw const ThermalPrintException('Printing stopped: the printer disconnected. Try again.');
    }
  }

  /// "192.168.1.50:9100" → (host, port); the port defaults to 9100.
  static (String, int) parseHostPort(String address) {
    final a = address.trim();
    final i = a.lastIndexOf(':');
    if (i < 0) return (a, 9100);
    return (a.substring(0, i), int.tryParse(a.substring(i + 1)) ?? 9100);
  }

  /// Raw TCP. flush() only means the OS took the bytes, and Wi-Fi modules drop
  /// what they have not printed when the socket closes; so the job ends with
  /// GS r 1 (paper status), answered only once everything before it is done.
  static Future<void> _network(String address, Uint8List bytes) async {
    final (host, port) = parseHostPort(address);
    if (host.isEmpty) throw const ThermalPrintException('Printer IP address not set');
    try {
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
      final done = socket.first;
      socket.add(bytes);
      socket.add(const [0x1D, 0x72, 0x01]);
      await socket.flush();
      try {
        await done.timeout(const Duration(seconds: 20));
      } on TimeoutException {
        // No GS r reply: the data is sent.
      } on StateError {
        // The printer closed the connection: it has the data.
      }
      socket.destroy();
    } on SocketException catch (e) {
      throw ThermalPrintException('Could not reach the printer at $host:$port. Check it is on the same network. (${e.message})');
    }
  }

  /// Windows USB: a RAW spooler job. A job without a datatype takes the
  /// driver's default, and a TEXT default mangles binary raster bytes.
  static void _writeRawWin32(String printerName, Uint8List bytes) {
    using((arena) {
      final handle = arena<IntPtr>();
      if (win.OpenPrinter(printerName.toNativeUtf16(allocator: arena), handle, nullptr) == 0) {
        throw ThermalPrintException('Windows printer "$printerName" not found');
      }
      try {
        final doc = arena<win.DOC_INFO_1>();
        doc.ref
          ..pDocName = 'Receipt'.toNativeUtf16(allocator: arena)
          ..pOutputFile = nullptr
          ..pDatatype = 'RAW'.toNativeUtf16(allocator: arena);
        if (win.StartDocPrinter(handle.value, 1, doc) == 0) throw const ThermalPrintException('Windows refused the print job');
        final buf = arena<Uint8>(bytes.length);
        buf.asTypedList(bytes.length).setAll(0, bytes);
        final written = arena<Uint32>();
        final ok = win.WritePrinter(handle.value, buf, bytes.length, written) != 0;
        win.EndDocPrinter(handle.value);
        if (!ok || written.value != bytes.length) {
          throw ThermalPrintException('The printer took ${written.value} of ${bytes.length} bytes');
        }
      } finally {
        win.ClosePrinter(handle.value);
      }
    });
  }
}
