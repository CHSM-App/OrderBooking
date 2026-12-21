import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:order_booking_app/core/location/location_tracker.dart';
import 'package:order_booking_app/data/api/api_service.dart';

/// Records trackLocation calls; [offline] makes them fail like no network.
class _FakeApi implements ApiService {
  final sent = <List<dynamic>>[];
  bool offline = false;
  bool onDuty = true;

  @override
  Future<dynamic> trackLocation(Map<String, dynamic> body) async {
    if (offline) throw Exception('no network');
    sent.add(body['points'] as List<dynamic>);
    return {'tracking': onDuty, 'accepted': (body['points'] as List).length};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Position _at(double lat) => Position(
      latitude: lat, longitude: 73.7, timestamp: DateTime.now(), accuracy: 9.876,
      altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0,
    );

void main() {
  test('one point per interval; offline points are kept and sent later', () async {
    final api = _FakeApi()..offline = true;
    final tracker = LocationTracker(api);

    tracker.onPosition(_at(15.1));
    tracker.onPosition(_at(15.2)); // within 5 minutes: dropped
    await Future<void>.delayed(Duration.zero);
    expect(api.sent, isEmpty);

    api.offline = false;
    await tracker.flush();
    expect(api.sent.single.length, 1);
    expect((api.sent.single.first as Map)['latitude'], 15.1);
    expect((api.sent.single.first as Map)['accuracy'], 9.88);
  });

  test('the server saying "not punched in" stops the tracker and drops the buffer', () async {
    final api = _FakeApi()..onDuty = false;
    final tracker = LocationTracker(api);
    tracker.onPosition(_at(15.1));
    await tracker.flush();
    expect(tracker.isRunning, isFalse);
    api.sent.clear();
    await tracker.flush();
    expect(api.sent, isEmpty);
  });
}
