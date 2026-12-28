// Which bills a payment settles, for the receipt: a line-for-line mirror of
// backend/src/lib/settle.js. test/core/settle_test.dart runs the same
// backend/test/unit/settle_cases.json: keep the two in step.

/// The shop's account before the payment, oldest first, in paise. The
/// opening balance is the first entry (a debit when owed, a credit when it
/// was an advance); [date] may be null (an undated opening balance).
class SettleEntry {
  final String no;
  final String? date;
  final int debit, credit;
  const SettleEntry({required this.no, this.date, required this.debit, required this.credit});
}

/// A bill this payment touched (paise): its amount, what this payment paid
/// and what is left after.
class SettleRow {
  final String no;
  final String? date;
  final int bill, paid, due;
  const SettleRow({required this.no, this.date, required this.bill, required this.paid, required this.due});
}

/// Every earlier credit pays debits oldest first, then [paid] carries on.
({int previous, int after, List<SettleRow> rows}) settle(List<SettleEntry> entries, int paid) {
  var credit = entries.fold<int>(0, (s, e) => s + e.credit);
  final previous = entries.fold<int>(0, (s, e) => s + e.debit - e.credit);
  var left = paid;
  final rows = <SettleRow>[];
  for (final e in entries) {
    if (e.debit <= 0) continue;
    final before = e.debit - credit > 0 ? e.debit - credit : 0;
    credit = credit - e.debit > 0 ? credit - e.debit : 0;
    if (before == 0 || left <= 0) continue;
    final pay = left < before ? left : before;
    left -= pay;
    rows.add(SettleRow(no: e.no, date: e.date, bill: e.debit, paid: pay, due: before - pay));
  }
  return (previous: previous, after: previous - paid, rows: rows);
}
