import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/screens/platform.dart';

void main() {
  const play = 'https://play.google.com/store/apps/details?id=com.vengurlatech.retail_pulse';

  test('update push: force blocks, optional offers, the pushed version or newer asks nothing', () {
    final force = updateNeed('1.0.5', const {}, {'mode': 'force', 'version': '1.0.6'});
    expect(force?.forced, true);
    expect(force?.latest, '1.0.6');
    expect(force?.storeUrl, play); // never a forced dialog without the store

    final optional = updateNeed('1.0.5', const {}, {'mode': 'optional', 'version': '1.0.6', 'store_url': 'https://x.test'});
    expect(optional?.forced, false);
    expect(optional?.storeUrl, 'https://x.test');

    expect(updateNeed('1.0.6', const {}, {'mode': 'force', 'version': '1.0.6'}), isNull);
    expect(updateNeed('1.0.10', const {}, {'mode': 'force', 'version': '1.0.9'}), isNull);
    expect(updateNeed('1.0.5', const {}, null), isNull);
  });

  test('update push: the server gate still applies, and the newer of the two is offered', () {
    final server = {'minVersion': '1.0.6', 'latestVersion': '1.0.7', 'storeUrl': 'https://store.test'};
    final s = updateNeed('1.0.5', server, null);
    expect(s?.forced, true);
    expect(s?.latest, '1.0.7');
    expect(s?.storeUrl, 'https://store.test');

    final both = updateNeed('1.0.6', {'latestVersion': '1.0.7'}, {'mode': 'optional', 'version': '1.0.8'});
    expect(both?.forced, false);
    expect(both?.latest, '1.0.8');
  });
}
