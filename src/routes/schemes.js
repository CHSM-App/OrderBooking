// Trade schemes (FEATURE_PLAN.md Phase 9). Admins keep them; everyone reads
// the live ones (the app previews them; the server applies them on its own).
const express = require('express');
const schemes = require('../services/schemes');
const { getPool } = require('../db');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

router.get('/', admin, async (req, res) => {
  res.json(await schemes.list(req.user.company_id));
});

// { schemes, units }: active and not ended; units = the free units' product and box size.
router.get('/active', async (req, res) => {
  res.json(await schemes.active(await getPool(), req.user.company_id));
});

const idOrNull = x => (v.isBlank(x) ? null : Number(x));

// Body: { scheme_id?, name, kind, product_id?, sub_item_id?, buy_qty?, free_sub_item_id?, free_qty?,
// slabs?: [{ min, pct }], amount?, region_id?, outlet_type?, starts_on, ends_on?, is_active? }.
router.post('/', admin, async (req, res) => {
  const b = req.body;
  v.assert(
    v.id(b.scheme_id, 'scheme_id'),
    v.str(b.name, 'name', { required: true, max: 80 }),
    v.oneOf(b.kind, 'kind', ['free', 'qty_pct', 'per_box', 'value_pct'], { required: true }),
    v.id(b.product_id, 'product_id'), v.id(b.sub_item_id, 'sub_item_id'),
    v.int(b.buy_qty, 'buy_qty', { min: 1, max: 100000 }),
    v.id(b.free_sub_item_id, 'free_sub_item_id'),
    v.int(b.free_qty, 'free_qty', { min: 1, max: 100000 }),
    b.slabs != null && v.arr(b.slabs, 'slabs', { min: 1, max: 10 }),
    ...(Array.isArray(b.slabs) ? b.slabs.flatMap((s, i) => [
      v.num(s && s.min, `slabs[${i}].min`, { required: true, min: 0.01, max: 99999999 }),
      v.num(s && s.pct, `slabs[${i}].pct`, { required: true, min: 0.01, max: 100, decimals: 2 }),
    ]) : []),
    v.money(b.amount, 'amount'),
    v.id(b.region_id, 'region_id'),
    v.oneOf(b.outlet_type, 'outlet_type', [1, 2]),
    v.str(b.starts_on, 'starts_on', { required: true, ...DATE }),
    v.str(b.ends_on, 'ends_on', DATE),
    b.is_active !== undefined && typeof b.is_active !== 'boolean' && 'is_active must be true or false',
  );
  const input = {
    scheme_id: idOrNull(b.scheme_id), name: b.name.trim(), kind: b.kind,
    product_id: idOrNull(b.product_id), sub_item_id: idOrNull(b.sub_item_id),
    buy_qty: idOrNull(b.buy_qty), free_sub_item_id: idOrNull(b.free_sub_item_id), free_qty: idOrNull(b.free_qty),
    slabs: Array.isArray(b.slabs) ? b.slabs.map(s => ({ min: Number(s.min), pct: Number(s.pct) })).sort((x, y) => x.min - y.min) : null,
    amount: v.isBlank(b.amount) ? null : Number(b.amount),
    region_id: idOrNull(b.region_id), outlet_type: idOrNull(b.outlet_type),
    starts_on: b.starts_on, ends_on: v.blankToNull(b.ends_on), is_active: b.is_active,
  };
  schemes.check(input);
  const id = await schemes.save(req.user, input);
  res.status(input.scheme_id ? 200 : 201).json({ success: true, scheme_id: id, message: 'Scheme saved' });
});

// Switches it off (old orders keep their scheme_id).
router.delete('/:id', admin, async (req, res) => {
  await schemes.remove(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Scheme switched off' });
});

module.exports = router;
