const { test } = require('node:test');
const assert = require('node:assert/strict');
const v = require('../../src/lib/validate');
const { priceOrder, toRupees } = require('../../src/lib/money');
const { clientTimeIst, IST_OFFSET_MS } = require('../../src/lib/dates');
const { createBatches, mergePolylines } = require('../../src/lib/geo');
const { normalizeMobile } = require('../../src/services/auth');
const { splitBatches } = require('../../scripts/migrate');

test('validate: text, numbers, enums, money', () => {
  assert.equal(v.str('abc', 'name', { max: 2 }), 'name must be at most 2 characters');
  assert.equal(v.str('', 'name', { required: true }), 'name is required');
  assert.equal(v.str(undefined, 'name'), null);
  assert.equal(v.num('NaN', 'n'), 'n must be a number');
  assert.equal(v.num(Infinity, 'n'), 'n must be a number');
  assert.equal(v.int(1.5, 'n'), 'n must be a whole number');
  assert.equal(v.money(10.005, 'price'), 'price allows at most 2 decimal places');
  assert.equal(v.money(100000000, 'price'), 'price must be at most 99999999.99');
  assert.equal(v.money(19.99, 'price'), null);
  assert.equal(v.oneOf('3', 'role', [2, 3]), null);
  assert.equal(v.oneOf(1, 'role', [2, 3]), 'role must be one of 2, 3');
  assert.equal(v.mobile('5123456789'), 'mobile_no must be a 10-digit mobile number');
  assert.notEqual(v.clientId('../etc', 'id'), null);
  assert.equal(v.clientId('srv-12', 'id'), null);
  assert.throws(() => v.assert(null, 'boom'), { status: 400, message: 'boom' });
  assert.throws(() => v.idParam('0'), { status: 400 });
  assert.equal(v.idParam('42'), 42);
});

test('validate: names are stored Title Case, the rest as typed', () => {
  assert.equal(v.titleCase('  ramesh kumar '), 'Ramesh Kumar');
  assert.equal(v.titleCase('ABC traders'), 'ABC Traders');
  assert.equal(v.titleCase('shree ganesh  kirana'), 'Shree Ganesh  Kirana');
  assert.equal(v.titleCase('éclair'), 'Éclair');
  assert.equal(v.titleCase('7up stores'), '7up Stores');
  assert.equal(v.titleCase(''), null);
  assert.equal(v.titleCase(null), null);
});

test('money: totals are exact and ignore float drift', () => {
  const total = lines => toRupees(priceOrder(lines).total);
  assert.equal(total([{ price: 0.1, quantity: 3 }]), 0.3);
  assert.equal(total([{ price: 19.99, quantity: 7 }]), 139.93);
  assert.equal(total([{ price: 0.1, quantity: 1 }, { price: 0.2, quantity: 1 }]), 0.3);
  assert.equal(total([{ price: 1234.56, quantity: 1000 }, { price: 0.01, quantity: 1 }]), 1234560.01);
});

test('dates: client times become IST wall time with a sane window', () => {
  const now = new Date('2026-12-19T06:00:00Z'); // 11:30 IST
  const wall = d => d.toISOString();
  // No zone = Indian wall time, kept as-is.
  assert.equal(wall(clientTimeIst('2026-12-19T10:15:00', now)), '2026-12-19T10:15:00.000Z');
  // With a zone = absolute instant, converted to IST.
  assert.equal(wall(clientTimeIst('2026-12-19T04:45:00Z', now)), '2026-12-19T10:15:00.000Z');
  assert.equal(wall(clientTimeIst('2026-12-19T10:15:00+05:30', now)), '2026-12-19T10:15:00.000Z');
  const serverNow = new Date(now.getTime() + IST_OFFSET_MS).toISOString();
  assert.equal(wall(clientTimeIst('2027-01-30T10:00:00', now)), serverNow, 'future -> server time');
  assert.equal(wall(clientTimeIst('2025-01-01T10:00:00', now)), serverNow, 'too old -> server time');
  assert.equal(wall(clientTimeIst('garbage', now)), serverNow);
  assert.equal(wall(clientTimeIst(null, now)), serverNow);
});

test('geo: overlapping batches and polyline merge', () => {
  const pts = Array.from({ length: 19 }, (_, i) => `${i},0`);
  const batches = createBatches(pts);
  assert.deepEqual(batches.map(b => b.length), [10, 10, 1].slice(0, batches.length));
  assert.equal(batches[1][0], batches[0][9], 'each batch starts at the previous end');
  assert.deepEqual(createBatches(['a']), []);
  const polyline = require('@mapbox/polyline');
  const merged = mergePolylines([polyline.encode([[1, 1], [2, 2]]), polyline.encode([[2, 2], [3, 3]])]);
  assert.deepEqual(polyline.decode(merged), [[1, 1], [2, 2], [3, 3]]);
});

test('auth: mobile normalisation (91-prefix bug)', () => {
  assert.equal(normalizeMobile('9876543210'), '9876543210');
  assert.equal(normalizeMobile('+91 98765 43210'), '9876543210');
  assert.equal(normalizeMobile('919876543210'), '9876543210');
  assert.equal(normalizeMobile('09876543210'), '9876543210');
  assert.equal(normalizeMobile('12345'), null);
  assert.equal(normalizeMobile('5876543210'), null);
});

test('migrate: GO batch splitting', () => {
  assert.deepEqual(splitBatches('SELECT 1\nGO\nSELECT 2\n  go  \n\nGO\n'), ['SELECT 1', 'SELECT 2']);
  assert.deepEqual(splitBatches('SELECT 1 -- GOOD\nGO'), ['SELECT 1 -- GOOD']);
});
