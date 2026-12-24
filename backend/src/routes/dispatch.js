// Dispatch and load sheets (FEATURE_PLAN.md Phase 9). Admins plan them; the
// person delivering (an SO, ASM or a driver's field account) sees theirs and
// marks each invoice.
const express = require('express');
const dispatch = require('../services/dispatch');
const uploads = require('../lib/uploads');
const limits = require('../middleware/limits');
const { requireRole } = require('../middleware/auth');
const { badRequest } = require('../lib/errors');
const { nowIst } = require('../lib/dates');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const ids = (list, name) => [
  v.arr(list, name, { min: 1, max: 300 }),
  ...(Array.isArray(list) ? list.map((x, i) => v.id(x, `${name}[${i}]`, { required: true })) : []),
];

// Query: from, to (default: the last 7 days to the next 7).
router.get('/', async (req, res) => {
  const { from, to } = req.query;
  v.assert(v.str(from, 'from', DATE), v.str(to, 'to', DATE));
  const day = n => new Date(nowIst().getTime() + n * 864e5).toISOString().slice(0, 10);
  res.json(await dispatch.list(req.user, { from: v.blankToNull(from) ?? day(-7), to: v.blankToNull(to) ?? day(7) }));
});

// Invoices that can be loaded: active, not delivered, not on an open dispatch.
router.get('/ready', admin, async (req, res) => {
  res.json(await dispatch.ready(req.user));
});

// Body: { dispatch_date, vehicle_no?, employee_id?, notes?, invoice_ids }.
router.post('/', admin, async (req, res) => {
  const b = req.body;
  v.assert(
    v.str(b.dispatch_date, 'dispatch_date', { required: true, ...DATE }),
    v.str(b.vehicle_no, 'vehicle_no', { max: 20 }),
    v.id(b.employee_id, 'employee_id'),
    v.str(b.notes, 'notes', { max: 300 }),
    ...ids(b.invoice_ids, 'invoice_ids'),
  );
  const unique = [...new Set(b.invoice_ids.map(Number))];
  const id = await dispatch.create(req.user, {
    dispatch_date: b.dispatch_date, vehicle_no: v.blankToNull(b.vehicle_no)?.toUpperCase() ?? null,
    employee_id: v.isBlank(b.employee_id) ? null : Number(b.employee_id), notes: v.blankToNull(b.notes), invoice_ids: unique,
  });
  res.status(201).json({ success: true, dispatch_id: id, message: 'Dispatch created' });
});

// The dispatch, its invoices (with lines) and the load sheet.
router.get('/:id', async (req, res) => {
  res.json(await dispatch.get(req.user, v.idParam(req.params.id)));
});

router.post('/:id/invoices', admin, async (req, res) => {
  v.assert(...ids(req.body.invoice_ids, 'invoice_ids'));
  await dispatch.addInvoices(req.user, v.idParam(req.params.id), [...new Set(req.body.invoice_ids.map(Number))]);
  res.json({ success: true, message: 'Invoices added' });
});

router.delete('/:id/invoices/:invoiceId', admin, async (req, res) => {
  await dispatch.removeInvoice(req.user, v.idParam(req.params.id), v.idParam(req.params.invoiceId, 'invoice_id'));
  res.json({ success: true, message: 'Invoice taken off' });
});

// Body: { status: delivered | partial | refused, returns (partial): [{ invoice_item_id, quantity, loose_qty }],
// note?, latitude?, longitude? }.
router.post('/:id/invoices/:invoiceId/deliver', async (req, res) => {
  const b = req.body;
  const returns = b.returns ?? [];
  v.assert(
    v.oneOf(b.status, 'status', ['delivered', 'partial', 'refused'], { required: true }),
    b.status === 'partial' && v.arr(returns, 'returns', { min: 1, max: 200 }),
    b.status !== 'partial' && returns.length > 0 && 'returns are only for a partial delivery',
    ...(Array.isArray(returns) ? returns.flatMap((l, i) => [
      v.id(l && l.invoice_item_id, `returns[${i}].invoice_item_id`, { required: true }),
      v.int(l && l.quantity, `returns[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(l && l.loose_qty, `returns[${i}].loose_qty`, { min: 0, max: 1000000 }),
    ]) : []),
    v.str(b.note, 'note', { max: 200 }),
    v.lat(b.latitude), v.lng(b.longitude),
  );
  const r = await dispatch.deliver(req.user, v.idParam(req.params.id), v.idParam(req.params.invoiceId, 'invoice_id'), {
    status: b.status, note: v.blankToNull(b.note),
    latitude: v.isBlank(b.latitude) ? null : Number(b.latitude), longitude: v.isBlank(b.longitude) ? null : Number(b.longitude),
    returns: returns.map(l => ({ invoice_item_id: Number(l.invoice_item_id), quantity: Number(l.quantity), loose_qty: Number(l.loose_qty) || 0 })),
  });
  res.json({ success: true, message: 'Saved', ...r });
});

// Proof of delivery: a photo (JPG or PNG, 5 MB), field "image".
router.post('/:id/invoices/:invoiceId/pod', limits.upload, uploads.single('pod'), async (req, res) => {
  try {
    if (!req.file) throw badRequest('No photo uploaded');
    await uploads.verifyStored(req.file);
    const url = uploads.urlFor('pod', req.user.company_id, req.file.filename);
    await dispatch.setPod(req.user, v.idParam(req.params.id), v.idParam(req.params.invoiceId, 'invoice_id'), url);
    res.json({ success: true, pod_url: url });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

router.post('/:id/close', admin, async (req, res) => {
  await dispatch.close(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Dispatch closed' });
});

module.exports = router;
