const { test } = require('node:test');
const assert = require('node:assert/strict');
const { fyOf, format, parseVanNo, vanSeries } = require('../../src/lib/numbering');
const { splitTax } = require('../../src/lib/gst');

test('numbering: the financial year rolls over on 1 April (IST date)', () => {
  assert.equal(fyOf('2027-03-31'), 26);
  assert.equal(fyOf('2027-04-01'), 27);
  assert.equal(fyOf('2026-12-24'), 26);
  assert.equal(fyOf('2100-01-15'), 99);
});

test('numbering: formats and parses within GST\'s 16 characters', () => {
  assert.equal(format('INV', 26, 1), 'INV/26/0001');
  assert.equal(format('ABCDEF', 26, 12345), 'ABCDEF/26/12345');
  assert.ok(format('ABCDEF', 26, 9999).length <= 16);
  assert.equal(format(vanSeries(12), 7, 3), 'V12/07/0003');
  assert.deepEqual(parseVanNo('V12/26/0007'), { series: 'V12', fy: 26, seq: 7 });
  assert.equal(parseVanNo('INV/26/0001'), null, 'not a van number');
  assert.equal(parseVanNo('V12/26/7'), null, 'seq has at least 4 digits');
  assert.equal(parseVanNo('V1234567/26/0000001'), null, 'over 16 characters');
  assert.equal(parseVanNo(null), null);
});

test('gst: intrastate halves per rate, the odd paisa to CGST; interstate is IGST', () => {
  const lines = [{ tax_rate: 5, tax: 101 }, { tax_rate: 5, tax: 100 }, { tax_rate: 18, tax: 1801 }, { tax_rate: null, tax: 0 }];
  assert.deepEqual(splitTax(lines, false), { cgst: 101 + 901, sgst: 100 + 900, igst: 0 });
  assert.deepEqual(splitTax(lines, true), { cgst: 0, sgst: 0, igst: 2002 });
  const s = splitTax(lines, false);
  assert.equal(s.cgst + s.sgst, 2002, 'halves add back exactly');
});
