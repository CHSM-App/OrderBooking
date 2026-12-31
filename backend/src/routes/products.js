const express = require('express');
const products = require('../services/products');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');
const { GST_RATES } = require('../lib/money');

const router = express.Router();

router.get('/', async (req, res) => {
  res.json(await products.list(req.user.company_id, req.user.kind === 'employee' ? req.user.id : null));
});

router.get('/report', requireRole('admin'), async (req, res) => {
  res.json(await products.report(req.user.company_id));
});

router.get('/:id', async (req, res) => {
  res.json(await products.details(req.user.company_id, v.idParam(req.params.id, 'product_id')));
});

router.post('/', requireRole('admin'), async (req, res) => {
  const b = req.body;
  const subtypes = b.subtypes ?? [];
  v.assert(
    v.id(b.product_id, 'product_id'),
    v.str(b.product_name, 'product_name', { required: true, max: 100 }),
    v.int(b.quantity_per_box, 'quantity_per_box', { min: 0, max: 1000000 }),
    v.str(b.hsn_code, 'hsn_code', { pattern: /^(\d{4}|\d{6}|\d{8})$/, patternMsg: 'HSN code must be 4, 6 or 8 digits' }),
    v.oneOf(b.tax_rate, 'tax_rate', GST_RATES),
    b.price_inclusive_tax !== undefined && typeof b.price_inclusive_tax !== 'boolean' && 'price_inclusive_tax must be true or false',
    v.arr(subtypes, 'subtypes', { max: 50 }),
    ...subtypes.flatMap((s, i) => [
      v.id(s.sub_item_id, `subtypes[${i}].sub_item_id`),
      v.str(s.measuring_unit, `subtypes[${i}].measuring_unit`, { required: true, max: 50 }),
      v.num(s.available_unit, `subtypes[${i}].available_unit`, { required: true, min: 0, max: 99999999.99, decimals: 2 }),
      v.money(s.price, `subtypes[${i}].price`),
      v.int(s.quantity_per_box, `subtypes[${i}].quantity_per_box`, { min: 0, max: 1000000 }),
      v.money(s.mrp, `subtypes[${i}].mrp`),
      v.str(s.barcode, `subtypes[${i}].barcode`, { max: 50 }),
      v.num(s.low_stock_threshold, `subtypes[${i}].low_stock_threshold`, { min: 0, max: 100000000 }),
    ]),
  );
  // Left out = keep (undefined); blank = clear (null). See services/products.js.
  const opt = (val, f = x => x) => (val === undefined ? undefined : v.isBlank(val) ? null : f(val));
  const productId = await products.save(req.user, {
    product_id: v.isBlank(b.product_id) ? null : Number(b.product_id),
    product_name: v.titleCase(b.product_name),
    quantity_per_box: b.product_id ? opt(b.quantity_per_box, Number) : (v.isBlank(b.quantity_per_box) ? 0 : Number(b.quantity_per_box)),
    hsn_code: opt(b.hsn_code, x => String(x).trim()),
    tax_rate: opt(b.tax_rate, Number),
    price_inclusive_tax: b.price_inclusive_tax,
    subtypes: subtypes.map(s => ({
      sub_item_id: v.isBlank(s.sub_item_id) ? null : Number(s.sub_item_id),
      measuring_unit: s.measuring_unit.trim(),
      available_unit: Number(s.available_unit),
      price: v.isBlank(s.price) ? null : Number(s.price),
      quantity_per_box: v.isBlank(s.quantity_per_box) ? null : Number(s.quantity_per_box),
      mrp: opt(s.mrp, Number),
      barcode: opt(s.barcode, x => String(x).trim()),
      // Stock itself moves only through /api/stock and documents (Phase 5).
      low_stock_threshold: opt(s.low_stock_threshold, Number),
    })),
  });
  res.status(b.product_id ? 200 : 201).json({
    success: true, product_id: productId, message: b.product_id ? 'Product updated successfully' : 'Product added successfully',
  });
});

// Body: [sub_item_id, ...] (as the app sends it).
router.delete('/subtypes', requireRole('admin'), async (req, res) => {
  const ids = req.body;
  v.assert(v.arr(ids, 'sub_item_ids', { min: 1, max: 100 }), ...(Array.isArray(ids) ? ids.map(i => v.id(i, 'sub_item_id', { required: true })) : []));
  const productId = await products.deleteSubtypes(req.user, ids.map(Number));
  res.json({ success: true, product_id: productId, message: 'Subtype deleted successfully. Product deactivated if no subtypes left.' });
});

module.exports = router;
