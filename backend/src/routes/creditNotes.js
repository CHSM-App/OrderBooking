const express = require('express');
const creditNotes = require('../services/creditNotes');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const REASONS = ['damaged', 'expired', 'unsold', 'rate_diff', 'other'];
const MODES = ['cash', 'upi', 'cheque', 'bank', 'other'];

// Query: shop_id, invoice_id, from, to, status. Employees see their own.
router.get('/', async (req, res) => {
  const q = req.query;
  v.assert(
    v.id(q.shop_id, 'shop_id'), v.id(q.invoice_id, 'invoice_id'), v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE),
    v.oneOf(q.status, 'status', ['active', 'cancelled']),
  );
  const n = val => (v.isBlank(val) ? null : Number(val));
  res.json(await creditNotes.list(req.user, {
    shop_id: n(q.shop_id), invoice_id: n(q.invoice_id), from: v.blankToNull(q.from), to: v.blankToNull(q.to),
    status: v.blankToNull(q.status),
  }));
});

router.get('/:id', async (req, res) => {
  res.json(await creditNotes.get(req.user, v.idParam(req.params.id, 'cn_id')));
});

// Goods returned against an invoice. Admin (office series), or an SO / admin
// in Field work while van sales are on, numbered from the phone (cn_no).
router.post('/', async (req, res) => {
  const b = req.body;
  const lines = b.lines;
  const field = req.user.kind === 'employee';
  v.assert(
    v.clientId(b.client_cn_id, 'client_cn_id', { required: field }),
    v.str(b.cn_no, 'cn_no', { required: field, max: 16 }),
    v.str(b.cn_date, 'cn_date', DATE),
    v.id(b.invoice_id, 'invoice_id', { required: true }),
    v.oneOf(b.reason, 'reason', REASONS, { required: true }),
    v.oneOf(b.settle_mode, 'settle_mode', ['adjust', 'refund'], { required: true }),
    v.oneOf(b.refund_mode, 'refund_mode', MODES),
    b.settle_mode === 'refund' && v.isBlank(b.refund_mode) && 'refund_mode is required for a refund',
    b.settle_mode === 'adjust' && !v.isBlank(b.refund_mode) && 'refund_mode is only for a refund',
    v.str(b.notes, 'notes', { max: 500 }),
    v.str(b.device_id, 'device_id', { max: 64 }),
    v.arr(lines, 'lines', { min: 1, max: 200 }),
    ...(Array.isArray(lines) ? lines.flatMap((l, i) => [
      v.id(l && l.invoice_item_id, `lines[${i}].invoice_item_id`, { required: true }),
      v.int(l && l.quantity, `lines[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(l && l.loose_qty, `lines[${i}].loose_qty`, { min: 0, max: 1000000 }),
    ]) : []),
  );
  if (!v.isBlank(b.cn_date)) {
    const ageDays = (Date.now() - Date.parse(`${b.cn_date}T00:00:00+05:30`)) / 864e5;
    v.assert((ageDays > 31 || ageDays < -1) && 'cn_date must be within the last 30 days');
  }
  const r = await creditNotes.create(req.user, {
    client_cn_id: v.blankToNull(b.client_cn_id), cn_no: v.blankToNull(b.cn_no), cn_date: v.blankToNull(b.cn_date),
    invoice_id: Number(b.invoice_id), reason: b.reason, settle_mode: b.settle_mode,
    refund_mode: v.blankToNull(b.refund_mode), notes: v.blankToNull(b.notes), device_id: v.blankToNull(b.device_id),
    lines: lines.map(l => ({
      invoice_item_id: Number(l.invoice_item_id), quantity: Number(l.quantity),
      loose_qty: v.isBlank(l.loose_qty) ? 0 : Number(l.loose_qty), restock: l.restock === true || l.restock === 1,
    })),
  });
  res.status(r.created ? 201 : 200).json({
    success: true, cn_id: r.cnId, message: r.created ? 'Credit note saved' : 'Credit note already saved',
  });
});

// Admin. Body: { reason }.
router.post('/:id/cancel', requireRole('admin'), async (req, res) => {
  const id = v.idParam(req.params.id, 'cn_id');
  v.assert(v.str(req.body.reason, 'reason', { required: true, max: 200 }));
  await creditNotes.cancel(req.user, id, req.body.reason.trim());
  res.json({ success: true, message: 'Credit note cancelled' });
});

module.exports = router;
