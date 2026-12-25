// Invoice-wise outstanding and ageing, computed on read (FEATURE_PLAN.md
// Phase 4): a shop's credits (receipts, adjusted credit notes) pay its
// debits (opening balance, invoices) oldest first; what is left of each debit
// is aged by its date. More credit than debit is an advance (negative balance).
// ponytail: payments are never pinned to an invoice; that needs a
// receipt_allocations table, when a customer asks for it.

const BUCKETS = [30, 60, 90]; // 0-30, 31-60, 61-90, 90+ days

const dayNo = d => Math.floor(Date.parse(`${String(d).slice(0, 10)}T00:00:00Z`) / 864e5);

// debits: [{ date: 'YYYY-MM-DD', amount }] (paise, any order); credit: paise;
// today: 'YYYY-MM-DD'. Returns paise { balance, buckets: [4], oldest_due }.
function age(debits, credit, today) {
  const sorted = [...debits].sort((a, b) => dayNo(a.date) - dayNo(b.date));
  const owed = sorted.reduce((s, d) => s + d.amount, 0);
  const buckets = [0, 0, 0, 0];
  let left = credit;
  let oldestDue = null;
  for (const d of sorted) {
    const paid = Math.min(Math.max(left, 0), d.amount);
    left -= paid;
    const due = d.amount - paid;
    if (due <= 0) continue;
    oldestDue ??= String(d.date).slice(0, 10);
    const days = dayNo(today) - dayNo(d.date);
    const i = BUCKETS.findIndex(limit => days <= limit);
    buckets[i === -1 ? 3 : i] += due;
  }
  return { balance: owed - credit, buckets, oldest_due: oldestDue };
}

module.exports = { age, BUCKETS };
