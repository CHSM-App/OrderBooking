// Quotations (FEATURE_PLAN.md Phase 8). Employees and admins; employees see
// and convert the ones in their name. The public page is GET /q/:token.
const express = require('express');
const quotations = require('../services/quotations');
const orderInput = require('../lib/orderInput');
const ledger = require('../services/ledger');
const v = require('../lib/validate');

const router = express.Router();

router.get('/', async (req, res) => {
  const { status, shop_id: shopId } = req.query;
  v.assert(v.oneOf(status, 'status', ['open', 'converted', 'cancelled']), v.id(shopId, 'shop_id'));
  res.json(await quotations.list(req.user, { status, shop_id: v.isBlank(shopId) ? null : Number(shopId) }));
});

// Body: an order (lib/orderInput.js) plus valid_until (YYYY-MM-DD, optional).
router.post('/', async (req, res) => {
  const b = req.body;
  v.assert(v.str(b.valid_until, 'valid_until', { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'valid_until must be YYYY-MM-DD' }));
  const q = await quotations.create(req.user, { ...orderInput.parse(b), valid_until: v.blankToNull(b.valid_until) });
  res.status(201).json({ success: true, message: 'Quotation saved', ...q });
});

router.get('/:id', async (req, res) => {
  res.json(await quotations.get(req.user, v.idParam(req.params.id)));
});

router.post('/:id/convert', async (req, res) => {
  const r = await quotations.convert(req.user, v.idParam(req.params.id));
  res.status(r.created ? 201 : 200).json({
    success: true, message: r.created ? 'Order placed' : 'Order already placed', order_id: r.order_id,
    warnings: await ledger.orderWarnings(req.user.company_id, r.order_id),
  });
});

router.post('/:id/cancel', async (req, res) => {
  await quotations.cancel(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Quotation cancelled' });
});

module.exports = router;
