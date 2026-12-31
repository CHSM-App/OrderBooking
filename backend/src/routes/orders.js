const express = require('express');
const orders = require('../services/orders');
const ledger = require('../services/ledger');
const { requireRole, requireField } = require('../middleware/auth');
const v = require('../lib/validate');
const orderInput = require('../lib/orderInput');

const router = express.Router();

const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

// Query (all optional): delivered (0|1), stage (open | credit | completed: the
// app's tabs), from, to (YYYY-MM-DD), region (name), type (1 shop, 2 distributor),
// status (pending_approval), q (order no., shop, employee, region, address,
// product), limit + offset (a page; without limit, every order).
router.get('/', requireRole('admin'), async (req, res) => {
  const q = req.query;
  v.assert(
    v.oneOf(q.delivered, 'delivered', [0, 1]), v.oneOf(q.stage, 'stage', ['open', 'credit', 'completed']),
    v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE),
    v.str(q.region, 'region', { max: 100 }), v.oneOf(q.type, 'type', [1, 2]),
    v.oneOf(q.status, 'status', ['pending_approval']), v.str(q.q, 'q', { max: 100 }),
    v.int(q.limit, 'limit', { min: 1, max: 100 }), v.int(q.offset, 'offset', { min: 0, max: 1000000 }),
  );
  const n = val => (v.isBlank(val) ? null : Number(val));
  res.json(await orders.listCompany(req.user.company_id, {
    delivered: n(q.delivered), stage: v.blankToNull(q.stage), from: v.blankToNull(q.from), to: v.blankToNull(q.to), region: v.blankToNull(q.region),
    type: n(q.type), status: v.blankToNull(q.status), search: v.blankToNull(q.q), limit: n(q.limit), offset: n(q.offset),
  }));
});

router.get('/mine', requireField, async (req, res) => {
  res.json(await orders.listMine(req.user));
});

// Days with open orders to deliver, today on: [{ delivery_date, orders, shops }]
// (the admin's: the company; an SO's: their own). For the phone's reminders.
router.get('/delivery-days', async (req, res) => {
  res.json(await orders.deliveryDays(req.user));
});

// Body matches the app's Order model (lib/orderInput.js), plus order_date,
// localOrderId (the offline id that makes a retry return the same order) and
// source: 'phone' for one taken over a call (default 'field'; the others are the server's).
router.post('/', async (req, res) => {
  const b = req.body;
  v.assert(
    v.str(b.order_date, 'order_date', { max: 40 }),
    v.clientId(b.localOrderId, 'localOrderId'),
    v.oneOf(b.source, 'source', ['field', 'phone']),
  );
  const { orderId, created } = await orders.create(req.user, {
    ...orderInput.parse(b),
    order_date: v.blankToNull(b.order_date),
    client_order_id: v.blankToNull(b.localOrderId),
  }, { source: b.source === 'phone' ? 'phone' : 'field' });
  res.status(created ? 201 : 200).json({
    success: true, order_id: orderId, message: created ? 'Order placed successfully' : 'Order already placed',
    warnings: await ledger.orderWarnings(req.user.company_id, orderId),
  });
});

// Order approval (Phase 9), admin. Body: { note? } / { reason? } (the SO sees it).
router.post('/:id/approve', requireRole('admin'), async (req, res) => {
  v.assert(v.str(req.body.note, 'note', { max: 200 }));
  await orders.decide(req.user, v.idParam(req.params.id), true, v.blankToNull(req.body.note));
  res.json({ success: true, message: 'Order approved' });
});

router.post('/:id/reject', requireRole('admin'), async (req, res) => {
  v.assert(v.str(req.body.reason, 'reason', { max: 190 }));
  await orders.decide(req.user, v.idParam(req.params.id), false, v.blankToNull(req.body.reason));
  res.json({ success: true, message: 'Order rejected' });
});

// Body: [{ order_id, delivered_on }] (as the app sends it). delivered_on is
// stored as the wall time given (the admin picks a date), so no age window.
router.post('/deliver', async (req, res) => {
  const list = req.body;
  v.assert(v.arr(list, 'deliveries', { min: 1, max: 500 }));
  const deliveries = list.map((d, i) => {
    v.assert(
      v.id(d && d.order_id, `deliveries[${i}].order_id`, { required: true }),
      v.str(d && d.delivered_on, `deliveries[${i}].delivered_on`, { required: true, max: 40 }),
    );
    const s = d.delivered_on.trim();
    const parsed = new Date(/(Z|[+-]\d{2}:?\d{2})$/.test(s) ? s : `${s.replace(' ', 'T')}Z`);
    v.assert(Number.isNaN(parsed.getTime()) && `deliveries[${i}].delivered_on is not a valid date`);
    return { order_id: Number(d.order_id), delivered_on: parsed };
  });
  await orders.markDelivered(req.user, deliveries);
  res.json({ success: true, message: 'Orders marked delivered' });
});

// Body: { reason }. Admins any order; employees their own. Online only.
router.post('/:id/cancel', async (req, res) => {
  const orderId = v.idParam(req.params.id, 'order_id');
  v.assert(v.str(req.body.reason, 'reason', { required: true, max: 200 }));
  await orders.cancel(req.user, orderId, req.body.reason.trim());
  res.json({ success: true, message: 'Order cancelled' });
});

// Body: { delivery_date: 'YYYY-MM-DD' | null }. Admins any order; employees their own. Online only.
router.post('/:id/delivery-date', async (req, res) => {
  const orderId = v.idParam(req.params.id, 'order_id');
  v.assert(v.str(req.body.delivery_date, 'delivery_date', DATE));
  await orders.reschedule(req.user, orderId, v.blankToNull(req.body.delivery_date));
  res.json({ success: true, message: 'Delivery date saved' });
});

module.exports = router;
