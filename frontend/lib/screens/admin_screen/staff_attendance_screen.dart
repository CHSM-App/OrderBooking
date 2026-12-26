import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';

// Attendance for staff who don't use the app (office, godown, drivers): the
// admin marks each day here. SOs and ASMs check in themselves.

const _kOrange = Color(0xFFE8720C);
const _statuses = {
  'present': ('P', 'Present', Colors.green),
  'half': ('H', 'Half day', Colors.orange),
  'absent': ('A', 'Absent', Colors.red),
  'leave': ('L', 'Leave', Colors.blueGrey),
};
String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);
String _month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

AppBar _bar(String title, {List<Widget>? actions}) =>
    AppBar(title: Text(title), backgroundColor: _kOrange, foregroundColor: Colors.white, actions: actions);

void _say(BuildContext context, String text, {bool bad = false}) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: bad ? Colors.red : null));

/// Add (s == null) or edit a staff member. True when saved.
Future<bool> _editStaff(BuildContext context, WidgetRef ref, [Map? s]) async {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(text: s?['staff_name'] ?? '');
  final designation = TextEditingController(text: s?['designation'] ?? '');
  final mobile = TextEditingController(text: s?['mobile'] ?? '');
  var active = s == null || s['active'] == true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        scrollable: true, // room for the keyboard on small phones
        title: Text(s == null ? 'Add staff' : 'Edit staff'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: name,
              maxLength: 50,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name' : null,
            ),
            TextFormField(
              controller: designation,
              maxLength: 50,
              decoration: const InputDecoration(labelText: 'Work (optional)', hintText: 'Driver, Godown, Office...'),
            ),
            TextFormField(
              controller: mobile,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              decoration: const InputDecoration(labelText: 'Mobile (optional)'),
              validator: (v) => (v ?? '').isEmpty || RegExp(r'^[6-9]\d{9}$').hasMatch(v!) ? null : '10-digit mobile number',
            ),
            if (s != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: const Text('Inactive staff leave the daily register'),
                value: active,
                onChanged: (v) => set(() => active = v),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          TextButton(
            onPressed: () async {
              if (!form.currentState!.validate()) return;
              final body = {
                'staff_name': name.text.trim(),
                'designation': designation.text.trim().isEmpty ? null : designation.text.trim(),
                'mobile': mobile.text.isEmpty ? null : mobile.text,
              };
              try {
                final api = ref.read(apiServiceProvider);
                if (s == null) {
                  await api.addStaff(body);
                } else {
                  await api.updateStaff(s['staff_id'] as int, {...body, 'active': active});
                }
                if (d.mounted) Navigator.pop(d, true);
              } catch (e) {
                if (d.mounted) _say(d, errorMessage(e), bad: true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  // No dispose(): the dialog still rebuilds its fields while animating out
  // (the keyboard closing), so disposing here throws. They are GC'd with it.
  return ok == true;
}

// ── The day's register ───────────────────────────────────────────────────────

class StaffAttendanceScreen extends ConsumerStatefulWidget {
  const StaffAttendanceScreen({super.key});

  @override
  ConsumerState<StaffAttendanceScreen> createState() => _StaffAttendanceScreenState();
}

class _StaffAttendanceScreenState extends ConsumerState<StaffAttendanceScreen> {
  DateTime _day = _dateOnly(DateTime.now());
  List<Map>? _rows;
  Object? _error;
  Map<int, String?> _saved = {};
  Map<int, String?> _marks = {};
  bool _saving = false;

  bool get _dirty => _marks.entries.any((e) => _saved[e.key] != e.value);
  bool get _isToday => _day == _dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _rows = null;
      _error = null;
    });
    try {
      final d = await ref.read(apiServiceProvider).getStaffAttendance({'date': _ymd(_day)}) as Map;
      final rows = (d['rows'] as List).cast<Map>();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _saved = {for (final r in rows) r['staff_id'] as int: r['status'] as String?};
        _marks = Map.of(_saved);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  // Unsaved marks are lost on leaving the day: ask first.
  Future<bool> _discardOk() async {
    if (!_dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text("This day's marks are not saved yet."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _goTo(DateTime day) async {
    if (!await _discardOk()) return;
    setState(() => _day = _dateOnly(day));
    await _load();
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(now.year - 2), lastDate: now);
    if (d != null) await _goTo(d);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiServiceProvider).saveStaffAttendance({
        'date': _ymd(_day),
        'marks': [
          for (final e in _marks.entries)
            if (_saved[e.key] != e.value) {'staff_id': e.key, 'status': e.value},
        ],
      });
      if (!mounted) return;
      setState(() => _saved = Map.of(_marks));
      _say(context, 'Attendance saved.');
    } catch (e) {
      if (mounted) _say(context, errorMessage(e), bad: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final marked = _marks.values.where((v) => v != null).length;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _discardOk() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: Colors.grey[50],
        appBar: _bar('Staff attendance', actions: [
          IconButton(
            tooltip: 'Monthly summary',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffAttendanceReportScreen()))
                .then((_) => _dirty ? null : _load()),
          ),
        ]),
        floatingActionButton: FloatingActionButton(
          backgroundColor: _kOrange,
          foregroundColor: Colors.white,
          tooltip: 'Add staff',
          onPressed: () async {
            if (await _discardOk() && context.mounted && await _editStaff(context, ref)) _load();
          },
          child: const Icon(Icons.person_add_alt_1),
        ),
        body: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(onPressed: () => _goTo(_day.subtract(const Duration(days: 1))), icon: const Icon(Icons.chevron_left)),
            TextButton(
              onPressed: _pickDay,
              child: Text(_isToday ? 'Today, ${_ymd(_day)}' : _ymd(_day), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            IconButton(onPressed: _isToday ? null : () => _goTo(_day.add(const Duration(days: 1))), icon: const Icon(Icons.chevron_right)),
          ]),
          Expanded(child: _body(rows)),
          if (rows != null && rows.isNotEmpty)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 84, 12), // clear of the add button
                child: Row(children: [
                  Expanded(child: Text('$marked of ${rows.length} marked')),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _kOrange),
                    onPressed: _dirty && !_saving ? _save : null,
                    child: Text(_saving ? 'Saving...' : 'Save'),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _body(List<Map>? rows) {
    if (_error != null) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(errorMessage(_error!)),
        TextButton(onPressed: _load, child: const Text('Retry')),
      ]));
    }
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No staff yet. Add office, godown or delivery staff with the + button to mark their attendance.',
              textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => setState(() {
            for (final id in _marks.keys) {
              _marks[id] ??= 'present';
            }
          }),
          icon: const Icon(Icons.done_all),
          label: const Text('Mark the rest present'),
        ),
      ),
      for (final r in rows)
        Card(
          child: ListTile(
            onTap: () async {
              if (await _discardOk() && mounted && await _editStaff(context, ref, r)) _load();
            },
            title: Text('${r['staff_name']}', style: TextStyle(color: r['active'] == true ? null : Colors.black45)),
            subtitle: Text([r['designation'], if (r['active'] != true) 'inactive'].whereType<String>().join(' · ')),
            trailing: SegmentedButton<String>(
              showSelectedIcon: false,
              emptySelectionAllowed: true, // tap the chosen one again to clear it
              style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              segments: [
                for (final e in _statuses.entries)
                  ButtonSegment(value: e.key, tooltip: e.value.$2, label: Text(e.value.$1, style: TextStyle(color: e.value.$3))),
              ],
              selected: {if (_marks[r['staff_id']] != null) _marks[r['staff_id']]!},
              onSelectionChanged: (s) => setState(() => _marks[r['staff_id'] as int] = s.firstOrNull),
            ),
          ),
        ),
    ]);
  }
}

// ── Monthly summary ──────────────────────────────────────────────────────────

class StaffAttendanceReportScreen extends ConsumerStatefulWidget {
  const StaffAttendanceReportScreen({super.key});

  @override
  ConsumerState<StaffAttendanceReportScreen> createState() => _StaffAttendanceReportScreenState();
}

class _StaffAttendanceReportScreenState extends ConsumerState<StaffAttendanceReportScreen> {
  DateTime _at = DateTime(DateTime.now().year, DateTime.now().month);
  late Future<dynamic> _data = _load();
  Future<dynamic> _load() => ref.read(apiServiceProvider).getStaffAttendanceReport({'month': _month(_at)});
  void _go(int months) => setState(() {
        _at = DateTime(_at.year, _at.month + months);
        _data = _load();
      });

  String _num(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  @override
  Widget build(BuildContext context) {
    final thisMonth = DateTime(DateTime.now().year, DateTime.now().month);
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: _bar('Staff attendance by month'),
      body: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)),
          Text(_month(_at), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          IconButton(onPressed: _at == thisMonth ? null : () => _go(1), icon: const Icon(Icons.chevron_right)),
        ]),
        Expanded(
          child: FutureBuilder<dynamic>(
            future: _data,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text(errorMessage(snap.error!)));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final rows = ((snap.data as Map)['rows'] as List).cast<Map>();
              if (rows.isEmpty) return const Center(child: Text('No staff yet.'));
              return ListView(padding: const EdgeInsets.all(12), children: [
                const Text('Days worked counts a half day as ½. Tap a person to edit them.', style: TextStyle(color: Colors.black54)),
                for (final r in rows)
                  Card(
                    child: ListTile(
                      onTap: () async {
                        if (await _editStaff(context, ref, r)) setState(() => _data = _load());
                      },
                      title: Text('${r['staff_name']}', style: TextStyle(color: r['active'] == true ? null : Colors.black45)),
                      subtitle: Text([
                        [r['designation'], if (r['active'] != true) 'inactive'].whereType<String>().join(' · '),
                        [for (final e in _statuses.entries) '${e.value.$1} ${r[e.key]}'].join('  '),
                      ].where((t) => t.isNotEmpty).join('\n')),
                      trailing: Text('${_num(r['days_worked'] as num)} days', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}
