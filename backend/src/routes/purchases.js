// Purchases from suppliers (FEATURE_PLAN.md Phase 5). Admin.
const express = require('express');
const purchases = require('../services/purchases');
const { GST_RATES } = require('../lib/money');
const { gstinValid } = require('../lib/gst');
const v = require('../lib/validate');

const router = express.Router();
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const n0 = val => (v.isBlank(val) ? 0 : Number(val));

function body(b) {
  const lines = b.lines;
  v.assert(
    v.str(b.supplier_name, 'supplier_name', { required: true, max: 100 }),
    v.str(b.supplier_gstin, 'supplier_gstin', { max: 15 }),
    !v.isBlank(b.supplier_gstin) && !gstinValid(String(b.supplier_gstin).trim().toUpperCase()) && 'supplier_gstin is not a valid GSTIN',
    v.str(b.bill_no, 'bill_no', { required: true, max: 30 }),
    v.str(b.bill_date, 'bill_date', { required: true, ...DATE }),
    v.money(b.discount_amount, 'discount_amount'),
    v.num(b.round_off, 'round_off', { min: -0.99, max: 0.99, decimals: 2 }),
    v.oneOf(b.payment_status, 'payment_status', ['unpaid', 'partial', 'paid']),
    v.money(b.amount_paid, 'amount_paid'),
    v.str(b.notes, 'notes', { max: 500 }),
    v.arr(lines, 'lines', { min: 1, max: 200 }),
    ...(Array.isArray(lines) ? lines.flatMap((l, i) => [
      v.id(l && l.sub_item_id, `lines[${i}].sub_item_id`, { required: true }),
      v.int(l && l.quantity, `lines[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(l && l.loose_qty, `lines[${i}].loose_qty`, { min: 0, max: 1000000 }),
      v.int(l && l.free_qty, `lines[${i}].free_qty`, { min: 0, max: 1000000 }),
      l && n0(l.quantity) === 0 && n0(l.loose_qty) === 0 && n0(l.free_qty) === 0 && `lines[${i}]: quantity is required`,
      v.money(l && l.rate, `lines[${i}].rate`, { required: true }),
      v.num(l && l.discount_pct, `lines[${i}].discount_pct`, { min: 0, max: 100, decimals: 2 }),
      v.oneOf(l && l.tax_rate, `lines[${i}].tax_rate`, GST_RATES),
      v.str(l && l.hsn_code, `lines[${i}].hsn_code`, { pattern: /^(\d{4}|\d{6}|\d{8})$/, patternMsg: 'HSN code must be 4, 6 or 8 digits' }),
      v.str(l && l.batch_no, `lines[${i}].batch_no`, { max: 30 }),
      v.str(l && l.mfg_date, `lines[${i}].mfg_date`, DATE),
      v.str(l && l.expiry_date, `lines[${i}].expiry_date`, DATE),
    ]) : []),
  );
  return {
    supplier_name: b.supplier_name.trim(),
    supplier_gstin: v.isBlank(b.supplier_gstin) ? null : String(b.supplier_gstin).trim().toUpperCase(),
    bill_no: b.bill_no.trim(), bill_date: b.bill_date, discount_amount: n0(b.discount_amount), round_off: n0(b.round_off),
    itc_eligible: b.itc_eligible !== false && b.itc_eligible !== 0,
    payment_status: b.payment_status || 'unpaid', amount_paid: n0(b.amount_paid), notes: v.blankToNull(b.notes),
    lines: lines.map(l => ({
      sub_item_id: Number(l.sub_item_id), quantity: n0(l.quantity), loose_qty: n0(l.loose_qty), free_qty: n0(l.free_qty),
      rate: Number(l.rate), discount_pct: n0(l.discount_pct), tax_rate: v.isBlank(l.tax_rate) ? null : Number(l.tax_rate),
      hsn_code: v.blankToNull(l.hsn_code), batch_no: v.blankToNull(l.batch_no),
      mfg_date: v.blankToNull(l.mfg_date), expiry_date: v.blankToNull(l.expiry_date),
    })),
  };
}

// Query: from, to, supplier.
router.get('/', async (req, res) => {
  const q = req.query;
  v.assert(v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE), v.str(q.supplier, 'supplier', { max: 100 }));
  res.json(await purchases.list(req.user, {
    from: v.blankToNull(q.from), to: v.blankToNull(q.to), supplier: v.blankToNull(q.supplier),
  }));
});

router.get('/suppliers', async (req, res) => {
  res.json(await purchases.suppliers(req.user));
});

router.get('/:id', async (req, res) => {
  res.json(await purchases.get(req.user, v.idParam(req.params.id, 'purchase_id')));
});

router.post('/', async (req, res) => {
  const id = await purchases.save(req.user, body(req.body));
  res.status(201).json({ success: true, purchase_id: id, message: 'Purchase saved' });
});

router.put('/:id', async (req, res) => {
  const id = v.idParam(req.params.id, 'purchase_id');
  await purchases.save(req.user, body(req.body), id);
  res.json({ success: true, purchase_id: id, message: 'Purchase updated' });
});

router.delete('/:id', async (req, res) => {
  await purchases.remove(req.user, v.idParam(req.params.id, 'purchase_id'));
  res.json({ success: true, message: 'Purchase deleted' });
});

module.exports = router;
