// Which bills a payment settles, for the receipt (FEATURE_PLAN.md Phase 4,
// computed on read like ageing.js). Mirrored line for line in
// frontend/lib/core/settle.dart; both run test/unit/settle_cases.json.
// entries: the shop's account before the payment, oldest first, in paise:
// [{ no, date, debit, credit }]. The opening balance is the first entry (a
// debit when owed, a credit when it was an advance). Every earlier credit pays
// debits oldest first, then `paid` carries on. rows: the bills this payment
// touched (bill: its amount, paid: by this payment, due: what is left after).
function settle(entries, paid) {
  let credit = entries.reduce((s, e) => s + e.credit, 0);
  const previous = entries.reduce((s, e) => s + e.debit - e.credit, 0);
  let left = paid;
  const rows = [];
  for (const e of entries) {
    if (e.debit <= 0) continue;
    const before = Math.max(e.debit - credit, 0);
    credit = Math.max(credit - e.debit, 0);
    if (before === 0 || left <= 0) continue;
    const pay = Math.min(left, before);
    left -= pay;
    rows.push({ no: e.no, date: e.date, bill: e.debit, paid: pay, due: before - pay });
  }
  return { previous, after: previous - paid, rows };
}

module.exports = { settle };
