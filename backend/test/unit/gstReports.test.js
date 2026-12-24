const { test } = require('node:test');
const assert = require('node:assert/strict');
const { buildPack, classify, reconcile2b } = require('../../src/lib/gstReports');

const OWN = '27AAPFU0939F1ZV'; // Maharashtra
const B2B_GSTIN = '29AAPFU0939F1ZR'; // Karnataka, a valid checksum
const line = (rate, taxable, over = {}) => ({
  product_name: 'Tea', hsn_code: '0902', measuring_unit: 'pcs', pieces: 10, tax_rate: rate,
  taxable_amount: taxable, tax_amount: Math.round(taxable * rate) / 100, ...over,
});
const invoice = (no, over = {}) => ({
  invoice_no: no, invoice_date: '2026-12-10', buyer_name: 'Shop', buyer_address: 'Road', buyer_gstin: null,
  supply_type: 'B2C', place_of_supply: '27', total: 1050, charges: [], lines: [line(5, 1000)], ...over,
});

test('classify: B2B needs a valid GSTIN; interstate B2C over Rs.1 lakh is B2CL', () => {
  assert.deepEqual(classify({ buyer_gstin: B2B_GSTIN, supply_type: 'B2B', total: 10 }, '27'),
    { b2b: true, b2cl: false, gstin: B2B_GSTIN, pos: '29', inter: true, badGstin: false });
  assert.equal(classify({ buyer_gstin: '29AAPFU0939F1ZX', supply_type: 'B2B', total: 10 }, '27').badGstin, true);
  assert.equal(classify({ supply_type: 'B2C', place_of_supply: '29', total: 150000 }, '27').b2cl, true);
  assert.equal(classify({ supply_type: 'B2C', place_of_supply: '29', total: 90000 }, '27').b2cl, false);
  assert.equal(classify({ supply_type: 'B2C', place_of_supply: '27', total: 150000 }, '27').b2cl, false, 'intrastate is never B2CL');
});

test('GSTR-1 pack: b2b, b2cl, b2cs, cdnr, hsn, docs and the cross-checks', () => {
  const pack = buildPack({
    business: { name: 'Acme', gstin: OWN },
    month: '2026-12',
    invoices: [
      invoice('INV/26/0001', { buyer_gstin: B2B_GSTIN, supply_type: 'B2B', place_of_supply: '29', total: 1180, lines: [line(18, 1000)] }),
      invoice('INV/26/0002', { place_of_supply: '29', total: 210000, lines: [line(5, 200000)] }), // B2CL
      invoice('INV/26/0003'), // intrastate B2C
      invoice('INV/26/0005', { charges: [{ name: 'Freight', amount: 100, tax_rate: 5, tax: 5 }], total: 1155 }),
    ],
    cancelled: [{ invoice_no: 'INV/26/0006' }],
    creditNotes: [{
      cn_no: 'CN/26/0001', cn_date: '2026-12-15', total: 118, buyer_name: 'Shop', buyer_gstin: B2B_GSTIN,
      supply_type: 'B2B', place_of_supply: '29', lines: [line(18, 100)],
    }],
    purchases: [{ bill_no: 'P1', bill_date: '2026-12-05', supplier_name: 'Mill', supplier_gstin: OWN, supplier_state: '27',
      taxable_amount: 500, cgst: 12.5, sgst: 12.5, igst: 0, itc_eligible: true, lines: [{ tax_rate: 5, taxable_amount: 500 }] }],
  });
  const g = pack.gstr1;
  assert.equal(g.b2b.length, 1);
  assert.deepEqual([g.b2b[0].igst, g.b2b[0].cgst], [180, 0], 'interstate B2B is IGST');
  assert.equal(g.b2cl.length, 1);
  assert.equal(g.b2cl[0].igst, 10000);
  assert.equal(g.b2cs.length, 1, 'the two intrastate B2C invoices share a rate row');
  assert.equal(g.b2cs[0].taxable_value, 2100, '1000 + 1000 + 100 freight');
  assert.deepEqual([g.b2cs[0].cgst, g.b2cs[0].sgst], [52.5, 52.5]);
  assert.equal(g.cdnr.length, 1);
  assert.equal(g.cdnr[0].taxable_value, 100);
  assert.equal(g.hsn_b2b[0].taxable_value, 900, 'credit note off the B2B HSN row');

  const docRow = g.docs.find(d => d.nature === 'Invoices for outward supply');
  assert.deepEqual([docRow.from, docRow.to, docRow.total, docRow.cancelled, docRow.net_issued], ['INV/26/0001', 'INV/26/0006', 5, 1, 4]);
  assert.ok(pack.issues.some(i => i.type === 'number_gap' && /INV\/26\/4/.test(i.message)), 'INV/26/0004 is missing');

  assert.equal(pack.reconciliation[0].result, 'PASS', 'GSTR-1 taxable = 3.1(a)');
  assert.equal(pack.reconciliation[1].result, 'PASS', 'HSN tax adds up');
  // GSTR-3B: output tax less the purchase's ITC.
  const s = Object.fromEntries(pack.gstr3b.summary.map(x => [x.head, x]));
  assert.equal(s.IGST.payable, 180 + 10000 - 18);
  assert.equal(s.CGST.net_itc, 12.5);
  assert.equal(pack.gstr3b.sections.find(x => x.key === '3.2').rows[0].taxable_value, 200000);
  assert.equal(pack.portal_json.b2cl[0].pos, '29');
  assert.equal(pack.portal_json.fp, '122026');
});

test('GSTR-2B: matched, tax mismatch, missing on either side', () => {
  const portal = { data: { docdata: { b2b: [{
    ctin: OWN, trdnm: 'Mill',
    inv: [
      { inum: 'P1', dt: '05-12-2026', val: 525, items: [{ cgst: 12.5, sgst: 12.5 }] },
      { inum: 'P2', dt: '06-12-2026', val: 210, items: [{ cgst: 5, sgst: 5 }] },
      { inum: 'P9', dt: '07-12-2026', val: 105, items: [{ cgst: 2.5, sgst: 2.5 }] },
    ],
  }] } } };
  const ours = [
    { supplier_name: 'Mill', supplier_gstin: OWN, bill_no: 'p 1', bill_date: '2026-12-05', total: 525, cgst: 12.5, sgst: 12.5, igst: 0 },
    { supplier_name: 'Mill', supplier_gstin: OWN, bill_no: 'P2', bill_date: '2026-12-06', total: 220, cgst: 10, sgst: 10, igst: 0 },
    { supplier_name: 'Other', supplier_gstin: B2B_GSTIN, bill_no: 'X1', bill_date: '2026-12-08', total: 100, cgst: 0, sgst: 0, igst: 5 },
  ];
  const r = reconcile2b(portal, ours);
  assert.deepEqual(r.matched.map(x => x.bill_no), ['p 1'], 'spaces and case ignored');
  assert.deepEqual(r.mismatched.map(x => [x.bill_no, x.portal_tax]), [['P2', 10]]);
  assert.deepEqual(r.missing_in_2b.map(x => x.bill_no), ['X1']);
  assert.deepEqual(r.missing_in_books.map(x => x.bill_no), ['P9']);
});
