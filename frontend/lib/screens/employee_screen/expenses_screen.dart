import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/numbering.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';
import 'package:uuid/uuid.dart';

// The SO's expense and travel-allowance claims (FEATURE_PLAN Phase 6). Online.

const _kOrange = Color(0xFFE8720C);
const _types = {'travel': 'Travel allowance', 'food': 'Food', 'stay': 'Stay', 'other': 'Other'};
const _statusColor = {'pending': Colors.orange, 'approved': Color(0xFF16A34A), 'rejected': Color(0xFFDC2626)};

class MyExpensesScreen extends ConsumerStatefulWidget {
  const MyExpensesScreen({super.key});

  @override
  ConsumerState<MyExpensesScreen> createState() => _MyExpensesScreenState();
}

class _MyExpensesScreenState extends ConsumerState<MyExpensesScreen> {
  late Future<List<dynamic>> _rows = ref.read(reportsRepositoryProvider).expenses({});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My expenses'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New claim'),
        onPressed: () async {
          final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const _ClaimForm()));
          if (done == true) setState(() { _rows = ref.read(reportsRepositoryProvider).expenses({}); });
        },
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _rows,
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(errorMessage(snap.error!))));
          final rows = snap.data;
          if (rows == null) return const Center(child: CircularProgressIndicator());
          if (rows.isEmpty) return const Center(child: Text('No claims yet'));
          return ListView(padding: const EdgeInsets.only(bottom: 80), children: [
            for (final c in rows.cast<Map>())
              ListTile(
                title: Text('${_types[c['type']] ?? c['type']} · ${c['claim_date']}'),
                subtitle: Text([
                  if (c['distance_km'] != null) '${c['distance_km']} km × ₹${c['rate_per_km']}',
                  if (c['description'] != null) '${c['description']}',
                  if (c['note'] != null) 'Note: ${c['note']}',
                ].join(' · ')),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₹${c['amount']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${c['status']}', style: TextStyle(fontSize: 12, color: _statusColor[c['status']])),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

class _ClaimForm extends ConsumerStatefulWidget {
  const _ClaimForm();

  @override
  ConsumerState<_ClaimForm> createState() => _ClaimFormState();
}

class _ClaimFormState extends ConsumerState<_ClaimForm> {
  String _type = 'travel';
  String _date = nowIst().toIso8601String().substring(0, 10);
  final _amount = TextEditingController();
  final _description = TextEditingController();
  File? _bill;
  Future<Map<String, dynamic>>? _ta;
  bool _saving = false;
  // Kept across retries of the same claim so a flaky network can't file it twice.
  final _clientId = const Uuid().v4();

  @override
  void initState() {
    super.initState();
    _loadTa();
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  void _loadTa() => _ta = _type == 'travel' ? ref.read(reportsRepositoryProvider).travelAllowance(_date) : null;

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text.trim());
    if (_type != 'travel' && (amount == null || amount <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter the amount.')));
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(reportsRepositoryProvider).claimExpense(
            date: _date,
            type: _type,
            amount: _type == 'travel' ? null : amount,
            description: _description.text.trim().isEmpty ? null : _description.text.trim(),
            clientClaimId: _clientId,
            bill: _bill,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New claim'), backgroundColor: _kOrange, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        DropdownButtonFormField<String>(
          value: _type,
          decoration: const InputDecoration(labelText: 'Type', border: OutlineInputBorder()),
          items: [for (final e in _types.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() {
            _type = v ?? 'other';
            _loadTa();
          }),
        ),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event),
          title: Text(_date),
          trailing: const Text('Change'),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, initialDate: DateTime.parse(_date), firstDate: now.subtract(const Duration(days: 60)), lastDate: now);
            if (d == null) return;
            setState(() {
              _date = d.toIso8601String().substring(0, 10);
              _loadTa();
            });
          },
        ),
        if (_type == 'travel')
          FutureBuilder<Map<String, dynamic>>(
            future: _ta,
            builder: (_, snap) {
              final t = snap.data;
              if (snap.hasError) return Text(errorMessage(snap.error!));
              if (t == null) return const LinearProgressIndicator();
              if (t['rate_per_km'] == null) return const Text('Your company has not set a travel rate yet.');
              return Card(
                child: ListTile(
                  title: Text('${t['distance_km']} km × ₹${t['rate_per_km']}'),
                  subtitle: const Text('From your check-ins that day'),
                  trailing: Text('₹${t['amount']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              );
            },
          )
        else
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))],
            decoration: const InputDecoration(labelText: 'Amount ₹', border: OutlineInputBorder()),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLength: 200,
          decoration: const InputDecoration(labelText: 'Details (optional)', border: OutlineInputBorder()),
        ),
        Row(children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(_bill == null ? 'Photo of the bill' : 'Retake'),
            onPressed: () async {
              final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 70, maxWidth: 1600);
              if (x != null) setState(() => _bill = File(x.path));
            },
          ),
          const SizedBox(width: 8),
          if (_bill != null) ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.file(_bill!, width: 56, height: 56, fit: BoxFit.cover)),
        ]),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(backgroundColor: _kOrange, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
          child: Text(_saving ? 'Sending…' : 'Submit claim'),
        ),
      ]),
    );
  }
}
