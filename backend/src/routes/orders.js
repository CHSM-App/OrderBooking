const express = require('express');
const orders = require('../services/orders');
const { requireRole, requireField } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

router.get('/', requireRole('admin'), async (req, res) => {
  res.json(await orders.listCompany(req.user.company_id));
});

router.get('/mine', requireField, async (req, res) => {
  res.json(await orders.listMine(req.user));
});

// Body matches the app's Order model. Client totals are ignored: the server
// recomputes them from price x quantity (src/lib/money.js).
router.post('/', async (req, res) => {
  const b = req.body;
  const items = b.items;
  v.assert(
    v.id(b.shop_id, 'shop_id', { required: true }),
    v.id(b.employee_id, 'employee_id'),
    v.str(b.order_date, 'order_date', { max: 40 }),
    v.clientId(b.localOrderId, 'localOrderId'),
    v.arr(items, 'items', { min: 1, max: 200 }),
    ...(Array.isArray(items) ? items.flatMap((it, i) => [
      v.id(it.product_id, `items[${i}].product_id`, { required: true }),
      v.id(it.sub_item_id, `items[${i}].sub_item_id`),
      v.int(it.quantity, `items[${i}].quantity`, { required: true, min: 1, max: 1000000 }),
      v.money(it.price, `items[${i}].price`, { required: true }),
    ]) : []),
  );
  const { orderId, created } = await orders.create(req.user, {
    shop_id: Number(b.shop_id),
    employee_id: v.isBlank(b.employee_id) ? null : Number(b.employee_id),
    order_date: v.blankToNull(b.order_date),
    client_order_id: v.blankToNull(b.localOrderId),
    items: items.map(it => ({
      product_id: Number(it.product_id),
      sub_item_id: v.isBlank(it.sub_item_id) ? null : Number(it.sub_item_id),
      quantity: Number(it.quantity),
      price: Number(it.price),
    })),
  });
  res.status(created ? 201 : 200).json({
    success: true, order_id: orderId, message: created ? 'Order placed successfully' : 'Order already placed',
  });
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

module.exports = router;
