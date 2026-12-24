// Monthly targets and achievement (FEATURE_PLAN.md Phase 9).
const express = require('express');
const targets = require('../services/targets');
const { requireRole, requireField } = require('../middleware/auth');
const { nowIst } = require('../lib/dates');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');
const MONTH = { pattern: /^\d{4}-(0[1-9]|1[0-2])$/, patternMsg: 'month must be YYYY-MM' };

const monthOf = q => {
  v.assert(v.str(q.month, 'month', MONTH));
  return v.blankToNull(q.month) ?? nowIst().toISOString().slice(0, 7);
};

// Query: month (default this month).
router.get('/', admin, async (req, res) => {
  res.json(await targets.list(req.user, monthOf(req.query)));
});

router.get('/mine', requireField, async (req, res) => {
  res.json(await targets.mine(req.user, monthOf(req.query)));
});

// Body: { employee_id, month, value_target?, new_outlets_target?, products?: [{ product_id, pieces_target }] }.
router.put('/', admin, async (req, res) => {
  const b = req.body;
  const products = b.products ?? [];
  v.assert(
    v.id(b.employee_id, 'employee_id', { required: true }),
    v.str(b.month, 'month', { required: true, ...MONTH }),
    v.money(b.value_target, 'value_target'),
    v.int(b.new_outlets_target, 'new_outlets_target', { min: 0, max: 100000 }),
    v.arr(products, 'products', { max: 100 }),
    ...(Array.isArray(products) ? products.flatMap((p, i) => [
      v.id(p && p.product_id, `products[${i}].product_id`, { required: true }),
      v.int(p && p.pieces_target, `products[${i}].pieces_target`, { required: true, min: 1, max: 100000000 }),
    ]) : []),
  );
  const id = await targets.save(req.user, {
    employee_id: Number(b.employee_id), month: b.month,
    value_target: v.isBlank(b.value_target) ? null : Number(b.value_target),
    new_outlets_target: v.isBlank(b.new_outlets_target) ? null : Number(b.new_outlets_target),
    products: products.map(p => ({ product_id: Number(p.product_id), pieces_target: Number(p.pieces_target) })),
  });
  res.json({ success: true, target_id: id, message: 'Target saved' });
});

router.delete('/:id', admin, async (req, res) => {
  await targets.remove(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Target removed' });
});

module.exports = router;
