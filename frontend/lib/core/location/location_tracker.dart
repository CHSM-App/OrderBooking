import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' show Permission, PermissionActions;
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/data/api/api_service.dart';

/// Shares an SO/ASM's location with their admin while they are punched in.
///
/// Runs as an Android foreground service (persistent notification), so it
/// keeps going with the app in the background or the screen locked; on iOS
/// through background location updates. It is only ever started after a
/// punch-in and stopped at punch-out, and the server ignores points outside
/// an open check-in.
class LocationTracker {
  final ApiService _api;

  LocationTracker(this._api);

  static const interval = Duration(minutes: 5);
  static const _maxBuffered = 300; // ~a day of 5-minute points

  StreamSubscription<Position>? _sub;
  DateTime? _lastQueued;
  bool _flushing = false;

  // ponytail: in-memory buffer. Points taken offline survive until the next
  // successful send, but not the app process being killed; move to SQLite if
  // admins report gaps after long offline stretches.
  final List<Map<String, dynamic>> _buffer = [];

  bool get isRunning => _sub != null;

  Future<void> start() async {
    if (_sub != null) return;
    // "While in use" is enough: a foreground service started from the app keeps
    // receiving locations in the background on Android, and iOS does the same
    // with background location updates enabled.
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return;
    // Android 13+: without this the "sharing your location" notice is hidden.
    // Tracking works either way; the employee should be able to see it.
    if (Platform.isAndroid) await Permission.notification.request();

    _sub = Geolocator.getPositionStream(locationSettings: _settings()).listen(
      onPosition,
      onError: (Object e) => debugPrint('Location stream error: $e'),
    );
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _buffer.clear();
    _lastQueued = null;
  }

  LocationSettings _settings() {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        intervalDuration: interval,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'RetailPulse',
          notificationText: 'Sharing your location with your admin while you are punched in',
          notificationChannelName: 'Live location',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.otherNavigation,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
        pauseLocationUpdatesAutomatically: false,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.high);
  }

  // iOS has no fixed interval, so every platform is throttled here as well.
  @visibleForTesting
  void onPosition(Position p) {
    final now = DateTime.now();
    if (_lastQueued != null && now.difference(_lastQueued!) < interval - const Duration(seconds: 15)) return;
    _lastQueued = now;
    _buffer.add({
      'latitude': p.latitude,
      'longitude': p.longitude,
      'accuracy': double.parse(p.accuracy.toStringAsFixed(2)),
      'recorded_at': (p.timestamp).toUtc().toIso8601String(),
    });
    if (_buffer.length > _maxBuffered) _buffer.removeRange(0, _buffer.length - _maxBuffered);
    flush();
  }

  /// Sends buffered points (up to 100 per call). Offline or a server error
  /// keeps them for the next attempt; off duty on the server stops tracking.
  Future<void> flush() async {
    if (_flushing || _buffer.isEmpty) return;
    _flushing = true;
    try {
      while (_buffer.isNotEmpty) {
        final batch = _buffer.take(100).toList();
        final res = await _api.trackLocation({'points': batch});
        _buffer.removeRange(0, batch.length);
        if (res is Map && res['tracking'] == false) {
          await stop();
          return;
        }
      }
    } catch (e) {
      // A rejected batch (bad data) would block the queue forever: drop it.
      if (isPermanentFailure(e) && _buffer.isNotEmpty) _buffer.removeRange(0, _buffer.length.clamp(0, 100));
    } finally {
      _flushing = false;
    }
  }
}

final locationTrackerProvider = Provider<LocationTracker>((ref) {
  final tracker = LocationTracker(ref.watch(apiServiceProvider));
  ref.onDispose(tracker.stop);
  return tracker;
});
