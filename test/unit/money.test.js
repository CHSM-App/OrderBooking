// The money engine against the shared cases in money_cases.json. The app's
// frontend/test/core/money_test.dart runs the SAME file through
// frontend/lib/core/money.dart, which proves the mirror is exact.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const cases = require('./money_cases.json');
const { priceOrder, roundOff, spread, listPrice } = require('../../src/lib/money');

for (const c of cases) {
  test(`money: ${c.name}`, () => {
    if (c.throws) {
      assert.throws(() => priceOrder(c.lines, c.opts), RangeError);
      return;
    }
    assert.deepEqual(priceOrder(c.lines, c.opts), c.expect);
  });
}

test('money: spread always adds up to the total', () => {
  for (const [total, weights] of [[100, [1, 1, 1]], [7, [3, 3, 3, 1]], [1, [5, 5]], [0, [1, 2]], [99, [0, 0]]]) {
    const parts = spread(total, weights);
    const sum = weights.some(Boolean) ? total : 0;
    assert.equal(parts.reduce((a, b) => a + b, 0), sum, `${total} over ${weights}`);
  }
});

test('money: price-list price (same cases in money_test.dart)', () => {
  assert.equal(listPrice(100, null, null), 100, 'no list');
  assert.equal(listPrice(100, -5, null), 95, '% off');
  assert.equal(listPrice(99.99, 10, null), 109.99, '10998.9 paise rounds to 10999');
  assert.equal(listPrice(100, 10, 80), 80, 'a fixed price wins');
  assert.equal(listPrice(null, 10, null), null, 'unit without a price');
});

test('money: round-off to the nearest rupee, half up', () => {
  assert.equal(roundOff(12522, true), -22);
  assert.equal(roundOff(12560, true), 40);
  assert.equal(roundOff(12550, true), 50);
  assert.equal(roundOff(12560, false), 0);
});
