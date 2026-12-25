const { test } = require('node:test');
const assert = require('node:assert/strict');
const { age } = require('../../src/lib/ageing');
const { ownDeviceNo, deviceSeries, format, KINDS } = require('../../src/lib/numbering');
const { returnedShare } = require('../../src/services/creditNotes');

test('ageing: credits pay the oldest debits first; the rest is aged by date', () => {
  const today = '2026-12-24';
  const debits = [
    { date: '2026-12-20', amount: 10000 }, // 4 days
    { date: '2026-08-01', amount: 5000 }, // 145 days, the oldest
    { date: '2026-11-10', amount: 7000 }, // 44 days
    { date: '2026-10-10', amount: 3000 }, // 75 days
  ];
  const a = age(debits, 6000, today);
  assert.equal(a.balance, 25000 - 6000);
  // 6000 pays 5000 (Aug) and 1000 of Oct: Oct 2000 left (61-90), Nov 7000 (31-60), Dec 10000 (0-30).
  assert.deepEqual(a.buckets, [10000, 7000, 2000, 0]);
  assert.equal(a.oldest_due, '2026-10-10');

  const advance = age([{ date: '2026-12-01', amount: 1000 }], 1500, today);
  assert.equal(advance.balance, -500, 'more paid than owed is an advance');
  assert.deepEqual(advance.buckets, [0, 0, 0, 0]);
  assert.equal(advance.oldest_due, null);

  assert.deepEqual(age([{ date: '2025-01-01', amount: 100 }], 0, today).buckets, [0, 0, 0, 100], '90+ days');
  assert.equal(age([], 0, today).balance, 0);
});

test('numbering: receipt and credit-note phone series', () => {
  assert.equal(deviceSeries('receipt', 12), 'R12');
  assert.equal(deviceSeries('credit_note', 12), 'C12');
  assert.equal(format(KINDS.receipt.office, 26, 1), 'RCPT/26/0001');
  assert.deepEqual(ownDeviceNo('R12/26/0003', 'receipt', 12, '2026-12-24'), { series: 'R12', fy: 26, seq: 3 });
  assert.equal(ownDeviceNo('R13/26/0003', 'receipt', 12, '2026-12-24'), null, 'another SO\'s series');
  assert.equal(ownDeviceNo('V12/26/0003', 'receipt', 12, '2026-12-24'), null, 'an invoice number');
  assert.equal(ownDeviceNo('R12/25/0003', 'receipt', 12, '2026-12-24'), null, 'another financial year');
  assert.ok(ownDeviceNo('C12/26/0001', 'credit_note', 12, '2027-03-31'), '31 March 2027 is still FY 26');
  assert.equal(ownDeviceNo('C12/26/0001', 'credit_note', 12, '2027-04-01'), null, '1 April starts FY 27');
});

test('returns: a share of the invoice line; the last return takes what is left', () => {
  // 3 boxes of 12 = 36 pieces, taxable 1000.00, tax 50.00.
  const line = { quantity: 3, loose_qty: 0, qty_per_box: 12, taxable_amount: 1000, tax_amount: 50,
    returned_units: 0, returned_taxable: 0, returned_tax: 0 };
  const first = returnedShare(line, 7); // 7 of 36
  assert.deepEqual(first, { taxable: Math.round(100000 * 7 / 36), tax: Math.round(5000 * 7 / 36) });
  const rest = returnedShare({ ...line, returned_units: 7, returned_taxable: first.taxable / 100, returned_tax: first.tax / 100 }, 29);
  assert.equal(first.taxable + rest.taxable, 100000, 'adds back to the paisa');
  assert.equal(first.tax + rest.tax, 5000);
});
