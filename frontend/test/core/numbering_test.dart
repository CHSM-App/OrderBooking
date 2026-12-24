// Same rules as backend/test/unit/invoicing.test.js.
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/numbering.dart';

void main() {
  test('the financial year rolls over on 1 April', () {
    expect(fyOf(DateTime(2027, 3, 31)), 26);
    expect(fyOf(DateTime(2027, 4, 1)), 27);
    expect(fyOf(DateTime(2026, 12, 24)), 26);
  });

  test('next numbers, and a new FY starts again at 1', () {
    var s = const VanSeries(series: 'V12', fy: 26, lastSeq: 6);
    final (a, s1) = s.next(DateTime(2027, 3, 31));
    expect(a, 'V12/26/0007');
    final (b, s2) = s1.next(DateTime(2027, 4, 1));
    expect(b, 'V12/27/0001');
    expect(s2.lastSeq, 1);
    s = s2;
  });

  test('merging with the server never goes backwards', () {
    const local = VanSeries(series: 'V12', fy: 26, lastSeq: 9);
    expect(local.merge(const VanSeries(series: 'V12', fy: 26, lastSeq: 4)).lastSeq, 9);
    expect(local.merge(const VanSeries(series: 'V12', fy: 26, lastSeq: 12)).lastSeq, 12);
    expect(local.merge(const VanSeries(series: 'V12', fy: 27, lastSeq: 0)).fy, 27);
  });
}
