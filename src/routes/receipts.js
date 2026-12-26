const express = require('express');
const receipts = require('../services/receipts');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const MODES = ['cash', 'upi', 'card', 'cheque', 'bank', 'other'];

// Query: shop_id, from, to, employee_id, status. Employees see their own.
router.get('/', async (req, res) => {
  const q = req.query;
  v.assert(
    v.id(q.shop_id, 'shop_id'), v.id(q.employee_id, 'employee_id'), v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE),
    v.oneOf(q.status, 'status', ['active', 'cancelled']),
  );
  const n = val => (v.isBlank(val) ? null : Number(val));
  res.json(await receipts.list(req.user, {
    shop_id: n(q.shop_id), employee_id: n(q.employee_id), from: v.blankToNull(q.from), to: v.blankToNull(q.to),
    status: v.blankToNull(q.status),
  }));
});

router.get('/:id', async (req, res) => {
  res.json(await receipts.get(req.user, v.idParam(req.params.id, 'receipt_id')));
});

// Admin (office series), or an SO / admin in Field work with the number from
// their phone's series (receipt_no). Offline safe on client_receipt_id.
router.post('/', async (req, res) => {
  const b = req.body;
  const tenders = b.tenders;
  const field = req.user.kind === 'employee';
  v.assert(
    v.clientId(b.client_receipt_id, 'client_receipt_id', { required: field }),
    v.str(b.receipt_no, 'receipt_no', { required: field, max: 16 }),
    v.str(b.receipt_date, 'receipt_date', DATE),
    v.id(b.shop_id, 'shop_id', { required: true }),
    v.str(b.notes, 'notes', { max: 500 }),
    v.str(b.device_id, 'device_id', { max: 64 }),
    v.clientId(b.client_order_id, 'client_order_id'),
    v.arr(tenders, 'tenders', { min: 1, max: 5 }),
    ...(Array.isArray(tenders) ? tenders.flatMap((t, i) => [
      v.oneOf(t && t.mode, `tenders[${i}].mode`, MODES, { required: true }),
      v.money(t && t.amount, `tenders[${i}].amount`, { required: true }),
      !v.isBlank(t && t.amount) && Number(t.amount) <= 0 && `tenders[${i}].amount must be more than 0`,
      v.str(t && t.reference, `tenders[${i}].reference`, { max: 40 }),
      v.str(t && t.cheque_date, `tenders[${i}].cheque_date`, DATE),
    ]) : []),
  );
  if (!v.isBlank(b.receipt_date)) {
    // Up to 30 days back (offline), never ahead.
    const ageDays = (Date.now() - Date.parse(`${b.receipt_date}T00:00:00+05:30`)) / 864e5;
    v.assert((ageDays > 31 || ageDays < -1) && 'receipt_date must be within the last 30 days');
  }
  const r = await receipts.create(req.user, {
    client_receipt_id: v.blankToNull(b.client_receipt_id), receipt_no: v.blankToNull(b.receipt_no),
    receipt_date: v.blankToNull(b.receipt_date), shop_id: Number(b.shop_id), notes: v.blankToNull(b.notes),
    device_id: v.blankToNull(b.device_id), client_order_id: v.blankToNull(b.client_order_id),
    tenders: tenders.map(t => ({
      mode: t.mode, amount: Number(t.amount), reference: v.blankToNull(t.reference), cheque_date: v.blankToNull(t.cheque_date),
    })),
  });
  res.status(r.created ? 201 : 200).json({
    success: true, receipt_id: r.receiptId, message: r.created ? 'Payment recorded' : 'Payment already recorded',
  });
});

// Admin. Body: { reason } ('bounced' for a cheque that came back).
router.post('/:id/cancel', requireRole('admin'), async (req, res) => {
  const id = v.idParam(req.params.id, 'receipt_id');
  v.assert(v.str(req.body.reason, 'reason', { required: true, max: 200 }));
  await receipts.cancel(req.user, id, req.body.reason.trim());
  res.json({ success: true, message: 'Receipt cancelled' });
});

module.exports = router;
