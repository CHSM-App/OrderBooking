const { test } = require('node:test');
const assert = require('node:assert/strict');
const { fefoPlan, units } = require('../../src/services/stock');
const { priceBill } = require('../../src/services/purchases');

test('stock: pieces from boxes and loose', () => {
  assert.equal(units(2, 3, 12), 27);
  assert.equal(units(5, 0, null), 5, 'no box size: plain count');
  assert.equal(units(0, 7, 12), 7);
});

test('stock: unbatched stock first, then first-expiry-first-out', () => {
  // Batches come in FEFO order from the query.
  const batches = [{ batch_id: 1, qty_remaining: 5 }, { batch_id: 2, qty_remaining: 10 }];
  assert.deepEqual(fefoPlan(3, 4, batches), { unbatched: 3, takes: [], short: 0 });
  assert.deepEqual(fefoPlan(12, 4, batches), { unbatched: 4, takes: [{ batch_id: 1, take: 5 }, { batch_id: 2, take: 3 }], short: 0 });
  assert.deepEqual(fefoPlan(25, 4, batches), { unbatched: 4, takes: [{ batch_id: 1, take: 5 }, { batch_id: 2, take: 10 }], short: 6 },
    'more than there is: the rest goes negative');
  assert.deepEqual(fefoPlan(2, -3, batches), { unbatched: 0, takes: [{ batch_id: 1, take: 2 }], short: 0 },
    'negative unbatched stock gives nothing');
});

test('purchases: priced like sales; free pieces cost nothing; interstate is IGST', () => {
  const cats = [{ qpb: 12 }, { qpb: null }];
  const bill = {
    supplier_gstin: '29AAPFU0939F1ZV', discount_amount: 0, round_off: -0.4,
    lines: [
      { rate: 120, quantity: 2, loose_qty: 6, free_qty: 12, discount_pct: 10, tax_rate: 18 }, // 2.5 boxes
      { rate: 50, quantity: 3, loose_qty: 0, free_qty: 0, discount_pct: 0, tax_rate: null },
    ],
  };
  const inState = priceBill(bill, cats, '29');
  // 2.5 boxes x 120 = 300, less 10% = 270, 18% tax = 48.60; 3 x 50 = 150 untaxed.
  assert.equal(inState.priced.lines[0].taxable, 27000);
  assert.equal(inState.priced.lines[0].tax, 4860);
  assert.equal(inState.priced.lines[1].taxable, 15000);
  assert.deepEqual(inState.split, { cgst: 2430, sgst: 2430, igst: 0 });
  assert.equal(inState.total, 27000 + 4860 + 15000 - 40);
  assert.equal(priceBill(bill, cats, '27').split.igst, 4860, 'supplier in another state');
});
