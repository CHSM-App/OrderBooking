import 'package:flutter/material.dart';
import 'package:order_booking_app/services/print/thermal_pdf.dart';
import 'package:order_booking_app/services/print/thermal_printer.dart';

const _linkLabel = {PrinterLink.bluetooth: 'Bluetooth', PrinterLink.lan: 'LAN / Wi-Fi', PrinterLink.usb: 'USB'};
const _linkIcon = {PrinterLink.bluetooth: Icons.bluetooth, PrinterLink.lan: Icons.wifi, PrinterLink.usb: Icons.usb};

/// This device's thermal printer: link, device, paper, test print, remove.
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  ThermalPrinterConfig? _saved;
  PrinterLink _link = ThermalPrinter.links.first;
  int _paper = 80;
  List<ThermalPrinterConfig>? _found; // null = not looked yet
  bool _busy = false;
  final _ip = TextEditingController();

  @override
  void initState() {
    super.initState();
    ThermalPrinter.saved().then((c) {
      if (!mounted || c == null) return;
      setState(() {
        _saved = c;
        if (ThermalPrinter.links.contains(c.link)) _link = c.link;
        _paper = c.paperMm;
        if (c.link == PrinterLink.lan) _ip.text = c.address;
      });
    });
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? Colors.red : null));
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find() => _run(() async {
        final found = await ThermalPrinter.available(_link, paperMm: _paper);
        if (mounted) setState(() => _found = found);
      });

  Future<void> _use(ThermalPrinterConfig c) async {
    final chosen = c.withPaper(_paper);
    await ThermalPrinter.save(chosen);
    setState(() => _saved = chosen);
    _snack('${chosen.name} saved');
  }

  void _useLan() {
    final a = _ip.text.trim();
    if (a.isEmpty) {
      _snack('Enter the printer\'s IP address', error: true);
      return;
    }
    _use(ThermalPrinterConfig(link: PrinterLink.lan, name: 'Network printer', address: a.contains(':') ? a : '$a:9100'));
  }

  Future<void> _setPaper(int mm) async {
    setState(() => _paper = mm);
    if (_saved != null) {
      final c = _saved!.withPaper(mm);
      await ThermalPrinter.save(c);
      if (mounted) setState(() => _saved = c);
    }
  }

  Future<void> _test() => _run(() async {
        final c = _saved!;
        await ThermalPrinter.printPdf(await ThermalPdf.testPage(c.roll), c);
        _snack('Test page sent to ${c.name}');
      });

  Future<void> _remove() async {
    await ThermalPrinter.save(null);
    setState(() => _saved = null);
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    return Scaffold(
      appBar: AppBar(title: const Text('Thermal printer')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_busy) const LinearProgressIndicator(),
          Card(
            child: saved == null
                ? const ListTile(leading: Icon(Icons.print_disabled), title: Text('No printer'), subtitle: Text('Bills print on A4/A5 until one is set up'))
                : Column(children: [
                    ListTile(
                      leading: Icon(_linkIcon[saved.link]),
                      title: Text(saved.name),
                      subtitle: Text('${_linkLabel[saved.link]} · ${saved.address} · ${saved.paperMm} mm'),
                    ),
                    OverflowBar(alignment: MainAxisAlignment.end, children: [
                      TextButton.icon(onPressed: _remove, icon: const Icon(Icons.delete_outline), label: const Text('Remove')),
                      FilledButton.icon(onPressed: _test, icon: const Icon(Icons.print), label: const Text('Test print')),
                    ]),
                    const SizedBox(height: 8),
                  ]),
          ),
          const SizedBox(height: 16),
          const Text('Paper', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [ButtonSegment(value: 58, label: Text('58 mm')), ButtonSegment(value: 80, label: Text('80 mm'))],
            selected: {_paper},
            onSelectionChanged: (s) => _setPaper(s.first),
          ),
          const SizedBox(height: 16),
          const Text('Connect a printer', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SegmentedButton<PrinterLink>(
            segments: [
              for (final l in ThermalPrinter.links) ButtonSegment(value: l, icon: Icon(_linkIcon[l]), label: Text(_linkLabel[l]!)),
            ],
            selected: {_link},
            onSelectionChanged: (s) => setState(() {
              _link = s.first;
              _found = null;
            }),
          ),
          const SizedBox(height: 12),
          if (_link == PrinterLink.lan)
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _ip,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'IP address', hintText: '192.168.1.50 or 192.168.1.50:9100', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _useLan, child: const Text('Use')),
            ])
          else ...[
            OutlinedButton.icon(
              onPressed: _find,
              icon: const Icon(Icons.search),
              label: Text(_link == PrinterLink.bluetooth ? 'Show paired printers' : 'Find USB printers'),
            ),
            if (_link == PrinterLink.bluetooth)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Pair the printer in the phone\'s Bluetooth settings first.', style: TextStyle(fontSize: 12, color: Colors.grey)),
              ),
            if (_found != null && _found!.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('None found', textAlign: TextAlign.center)),
            for (final c in _found ?? const <ThermalPrinterConfig>[])
              ListTile(
                leading: Icon(_linkIcon[c.link]),
                title: Text(c.name),
                subtitle: Text(c.address),
                trailing: saved?.address == c.address ? const Icon(Icons.check, color: Colors.green) : null,
                onTap: () => _use(c),
              ),
          ],
        ]),
      ),
    );
  }
}
