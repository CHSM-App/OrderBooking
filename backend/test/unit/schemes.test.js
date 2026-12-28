// Trade schemes (lib/schemes.js). The app's test/core/schemes_test.dart runs
// the same cases against core/schemes.dart: keep the two in step.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { applySchemes } = require('../../src/lib/schemes');
const { priceOrder } = require('../../src/lib/money');

const DATE = '2026-12-24';
const SHOP = { region_id: 1, outlet_type: 1 };
const line = (o = {}) => ({ product_id: 7, sub_item_id: 1, quantity: 10, loose_qty: 0, qty_per_box: 12, price: 100,
  discount_pct: 0, discount_amount: 0, ...o });
const scheme = (o = {}) => ({ scheme_id: 1, name: 'S', starts_on: '2026-12-01', ends_on: null, region_id: null, outlet_type: null,
  product_id: null, sub_item_id: 1, ...o });
const run = (lines, schemes, order, units) => applySchemes(lines, schemes, { date: DATE, shop: SHOP, units }, order);

test('no scheme: lines and the typed order discount stay', () => {
  const r = run([line({ discount_pct: 5 })], [], { discount_amount: 20 });
  assert.equal(r.lines[0].discount_pct, 5);
  assert.equal(r.lines[0].scheme_id, null);
  assert.deepEqual(r.order, { discount_pct: 0, discount_amount: 20 });
  assert.deepEqual(r.applied, []);
});

test('qty slab: the highest slab reached; part boxes count; below the first slab the typed discount stays', () => {
  const s = scheme({ kind: 'qty_pct', slabs: [{ min: 10, pct: 2 }, { min: 20, pct: 3 }] });
  assert.equal(run([line({ quantity: 25 })], [s]).lines[0].discount_pct, 3);
  assert.equal(run([line({ quantity: 10 })], [s]).lines[0].discount_pct, 2);
  const short = run([line({ quantity: 9, loose_qty: 11, discount_amount: 4 })], [s]).lines[0];
  assert.deepEqual([short.discount_pct, short.discount_amount, short.scheme_id], [0, 4, null]);
  const typed = run([line({ quantity: 10, discount_amount: 50 })], [s]).lines[0];
  assert.deepEqual([typed.discount_pct, typed.discount_amount, typed.scheme_id], [2, 0, 1], 'the scheme replaces a typed discount');
});

test('per box: whole boxes only, any unit of the product', () => {
  const s = scheme({ kind: 'per_box', sub_item_id: null, product_id: 7, amount: 5 });
  const l = run([line({ sub_item_id: 9, quantity: 3, loose_qty: 6 })], [s]).lines[0];
  assert.deepEqual([l.discount_amount, l.discount_pct, l.scheme_id], [15, 0, 1]);
});

test('two line schemes: the one worth more wins', () => {
  const pct = scheme({ scheme_id: 1, kind: 'qty_pct', slabs: [{ min: 1, pct: 2 }] });
  const box = scheme({ scheme_id: 2, kind: 'per_box', amount: 5 });
  assert.equal(run([line()], [pct, box]).lines[0].scheme_id, 2); // Rs.50 beats Rs.20
  const tie = scheme({ scheme_id: 3, kind: 'per_box', amount: 2 });
  assert.equal(run([line()], [tie, pct]).lines[0].scheme_id, 1, 'a tie: the lower scheme_id');
});

test('free goods: whole sets, same unit or another; a missing free unit adds nothing', () => {
  const same = scheme({ kind: 'free', buy_qty: 10, free_qty: 1 });
  const r = run([line({ quantity: 25 })], [same]);
  assert.equal(r.lines.length, 2);
  assert.deepEqual(r.lines[1], { product_id: 7, sub_item_id: 1, quantity: 2, loose_qty: 0, qty_per_box: 12, price: 0,
    discount_pct: 0, discount_amount: 0, scheme_id: 1, free: true });
  assert.equal(run([line({ quantity: 9, loose_qty: 11 })], [same]).lines.length, 1);

  const other = scheme({ kind: 'free', buy_qty: 5, free_sub_item_id: 4, free_qty: 3 });
  const units = new Map([[4, { product_id: 8, qty_per_box: null }]]);
  const r2 = run([line({ quantity: 10 })], [other], {}, units);
  assert.deepEqual([r2.lines[1].product_id, r2.lines[1].sub_item_id, r2.lines[1].quantity, r2.lines[1].qty_per_box], [8, 4, 6, null]);
  assert.equal(run([line({ quantity: 10 })], [other]).lines.length, 1);
});

test('free goods: a price-0 line (given free by hand) earns nothing', () => {
  const same = scheme({ kind: 'free', buy_qty: 10, free_qty: 1 });
  const r = run([line({ quantity: 25, price: 0 })], [same]);
  assert.equal(r.lines.length, 1);
  assert.deepEqual(r.applied, []);
});

test('order value slab: on gross before discounts, replaces the typed order discount', () => {
  const s = scheme({ kind: 'value_pct', sub_item_id: null, slabs: [{ min: 1000, pct: 1 }, { min: 5000, pct: 2.5 }] });
  const r = run([line({ quantity: 60, discount_pct: 10 })], [s], { discount_amount: 100 });
  assert.deepEqual(r.order, { discount_pct: 2.5, discount_amount: 0 });
  assert.deepEqual(run([line({ quantity: 5 })], [s], { discount_amount: 100 }).order, { discount_pct: 0, discount_amount: 100 });
});

test('dates, region and outlet type limit a scheme', () => {
  const base = { kind: 'qty_pct', slabs: [{ min: 1, pct: 2 }] };
  for (const s of [
    scheme({ ...base, ends_on: '2026-12-23' }),
    scheme({ ...base, starts_on: '2026-12-25' }),
    scheme({ ...base, region_id: 2 }),
    scheme({ ...base, outlet_type: 2 }),
  ]) assert.equal(run([line()], [s]).lines[0].scheme_id, null);
  assert.equal(run([line()], [scheme({ ...base, region_id: 1, outlet_type: 1, ends_on: DATE })]).lines[0].scheme_id, 1);
});

test('with the money engine: the discount goes before GST; a free line is 0', () => {
  const s1 = scheme({ scheme_id: 1, kind: 'qty_pct', slabs: [{ min: 10, pct: 2 }] });
  const s2 = scheme({ scheme_id: 2, kind: 'free', buy_qty: 10, free_qty: 1 });
  const r = run([line({ tax_rate: 18 })], [s1, s2]);
  const p = priceOrder(r.lines.map(l => ({ ...l, tax_rate: 18 })), { gst: true, ...r.order });
  assert.deepEqual([p.lines[0].taxable, p.lines[0].tax, p.lines[1].total], [98000, 17640, 0]);
  assert.equal(p.total, 115640);
  assert.deepEqual(r.applied.map(a => a.scheme_id), [1, 2]);
});
