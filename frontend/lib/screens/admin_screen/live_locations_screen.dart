import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/domain/models/live_location.dart';

/// Where every punched-in SO/ASM is right now (their phones report every
/// 5 minutes; see LocationTracker). Refreshes every minute.
class LiveLocationsScreen extends ConsumerStatefulWidget {
  const LiveLocationsScreen({super.key});

  @override
  ConsumerState<LiveLocationsScreen> createState() => _LiveLocationsScreenState();
}

class _LiveLocationsScreenState extends ConsumerState<LiveLocationsScreen> {
  static const _soColor = Color(0xFFF57C00);
  static const _asmColor = Color(0xFF1976D2);
  // Older than this means the phone stopped reporting (no signal, battery
  // saver, app killed): shown as "stale".
  static const _staleAfter = Duration(minutes: 15);

  List<LiveLocation> _people = [];
  String? _error;
  bool _loading = true;
  Timer? _timer;
  GoogleMapController? _map;
  bool _fitted = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _map?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final people = await ref.read(apiServiceProvider).liveLocations();
      if (!mounted) return;
      setState(() {
        _people = people;
        _error = null;
        _loading = false;
      });
      if (!_fitted) _fitAll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = errorMessage(e);
        _loading = false;
      });
    }
  }

  void _fitAll() {
    if (_map == null || _people.isEmpty) return;
    _fitted = true;
    if (_people.length == 1) {
      _map!.animateCamera(CameraUpdate.newLatLngZoom(_pos(_people.first), 14));
      return;
    }
    final lats = _people.map((p) => p.latitude);
    final lngs = _people.map((p) => p.longitude);
    _map!.animateCamera(CameraUpdate.newLatLngBounds(
      LatLngBounds(
        southwest: LatLng(lats.reduce((a, b) => a < b ? a : b), lngs.reduce((a, b) => a < b ? a : b)),
        northeast: LatLng(lats.reduce((a, b) => a > b ? a : b), lngs.reduce((a, b) => a > b ? a : b)),
      ),
      60,
    ));
  }

  LatLng _pos(LiveLocation p) => LatLng(p.latitude, p.longitude);

  String _role(LiveLocation p) => p.roleId == 1 ? 'Admin' : p.roleId == 3 ? 'ASM' : 'SO';

  String _ago(DateTime? t) {
    if (t == null) return '—';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    return '${d.inHours} h ${d.inMinutes % 60} min ago';
  }

  bool _stale(LiveLocation p) => p.lastSeen == null || DateTime.now().difference(p.lastSeen!) > _staleAfter;

  Set<Marker> get _markers => _people
      .map((p) => Marker(
            markerId: MarkerId('emp_${p.empId}'),
            position: _pos(p),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              _stale(p) ? BitmapDescriptor.hueRed : (p.roleId == 3 ? BitmapDescriptor.hueAzure : BitmapDescriptor.hueOrange),
            ),
            infoWindow: InfoWindow(title: '${p.name} (${_role(p)})', snippet: 'Seen ${_ago(p.lastSeen)}'),
          ))
      .toSet();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live locations'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh')],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: GoogleMap(
              initialCameraPosition: const CameraPosition(target: LatLng(20.5937, 78.9629), zoom: 4.5), // India
              markers: _markers,
              zoomControlsEnabled: true,
              onMapCreated: (c) {
                _map = c;
                _fitAll();
              },
            ),
          ),
          Expanded(flex: 2, child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildList() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, textAlign: TextAlign.center),
          TextButton(onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }
    if (_people.isEmpty) {
      return const Center(child: Text('Nobody is punched in right now.'));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        itemCount: _people.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final p = _people[i];
          final stale = _stale(p);
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: (p.roleId == 3 ? _asmColor : _soColor).withValues(alpha: 0.15),
              child: Text(_role(p), style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: p.roleId == 3 ? _asmColor : _soColor)),
            ),
            title: Text(p.name),
            subtitle: Text(
              stale ? 'No update for ${_ago(p.lastSeen)} — phone may be offline' : 'Seen ${_ago(p.lastSeen)}',
              style: TextStyle(color: stale ? Colors.red : null),
            ),
            trailing: const Icon(Icons.my_location_rounded),
            onTap: () => _map?.animateCamera(CameraUpdate.newLatLngZoom(_pos(p), 16)),
          );
        },
      ),
    );
  }
}
