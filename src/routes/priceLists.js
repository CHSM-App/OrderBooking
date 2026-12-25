const express = require('express');
const priceLists = require('../services/priceLists');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

// Body: { name, adjust_pct?, items?: [{ sub_item_id, price }] }
function body(b) {
  const items = b.items ?? [];
  v.assert(
    v.str(b.name, 'name', { required: true, max: 60 }),
    v.num(b.adjust_pct, 'adjust_pct', { min: -90, max: 500, decimals: 2 }),
    v.arr(items, 'items', { max: 2000 }),
    ...(Array.isArray(items) ? items.flatMap((it, i) => [
      v.id(it && it.sub_item_id, `items[${i}].sub_item_id`, { required: true }),
      v.money(it && it.price, `items[${i}].price`, { required: true }),
    ]) : []),
  );
  const ids = items.map(it => Number(it.sub_item_id));
  v.assert(new Set(ids).size !== ids.length && 'A unit may appear only once in a price list');
  const adjust = v.isBlank(b.adjust_pct) ? null : Number(b.adjust_pct);
  return {
    name: b.name.trim(),
    adjust_pct: adjust === 0 ? null : adjust,
    items: items.map(it => ({ sub_item_id: Number(it.sub_item_id), price: Number(it.price) })),
  };
}

// Everyone: the app caches the lists to price orders offline.
router.get('/', async (req, res) => {
  res.json(await priceLists.list(req.user.company_id));
});

router.post('/', requireRole('admin'), async (req, res) => {
  const id = await priceLists.save(req.user, body(req.body));
  res.status(201).json({ success: true, price_list_id: id, message: 'Price list saved' });
});

router.put('/:id', requireRole('admin'), async (req, res) => {
  const id = v.idParam(req.params.id, 'price_list_id');
  await priceLists.save(req.user, { ...body(req.body), price_list_id: id });
  res.json({ success: true, price_list_id: id, message: 'Price list saved' });
});

router.delete('/:id', requireRole('admin'), async (req, res) => {
  await priceLists.remove(req.user, v.idParam(req.params.id, 'price_list_id'));
  res.json({ success: true, message: 'Price list deleted' });
});

module.exports = router;
