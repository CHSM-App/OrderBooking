import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/screens/platform.dart';

void main() {
  test('appVersion matches pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':')[1].trim().split('+').first, appVersion);
  });

  test('version comparison', () {
    expect(isOlder('1.0.3', '1.0.10'), isTrue);
    expect(isOlder('1.2.0', '1.10'), isTrue);
    expect(isOlder('2.0.0', '1.9.9'), isFalse);
    expect(isOlder('1.0.3', '1.0.3'), isFalse);
    expect(isOlder('1.0.3', null), isFalse);
  });

  test("the employee list's last seen", () {
    expect(lastSeen(null, null), '');
    expect(lastSeen(null, '1.0.3'), 'v1.0.3');
    final threeHours = DateTime.now().toUtc().subtract(const Duration(hours: 3, minutes: 1)).toIso8601String();
    expect(lastSeen(threeHours, '1.0.3'), 'Seen 3h ago · v1.0.3');
    expect(lastSeen(DateTime.now().toUtc().toIso8601String(), null), 'Seen just now');
  });
}
