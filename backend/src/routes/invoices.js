const express = require('express');
const invoices = require('../services/invoices');
const { requireRole, requireField } = require('../middleware/auth');
const { GST_RATES } = require('../lib/money');
const v = require('../lib/validate');

const router = express.Router();

const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const num0 = val => (v.isBlank(val) ? 0 : Number(val));
const oneDiscount = (o, name) => !v.isBlank(o.discount_pct) && Number(o.discount_pct) !== 0
  && !v.isBlank(o.discount_amount) && Number(o.discount_amount) !== 0 && `${name}: give a % or a ₹ discount, not both`;

// Additional charges (freight, loading): [{ name, amount, tax_rate? }].
function charges(list) {
  const c = list ?? [];
  v.assert(
    v.arr(c, 'charges', { max: 10 }),
    ...(Array.isArray(c) ? c.flatMap((x, i) => [
      v.str(x && x.name, `charges[${i}].name`, { required: true, max: 40 }),
      v.money(x && x.amount, `charges[${i}].amount`, { required: true }),
      v.oneOf(x && x.tax_rate, `charges[${i}].tax_rate`, GST_RATES),
    ]) : []),
  );
  return c.map(x => ({ name: x.name.trim(), amount: Number(x.amount), tax_rate: v.isBlank(x.tax_rate) ? null : Number(x.tax_rate) }));
}

// The van series for this phone (SOs and admins in Field work). Binds the
// series to the phone on first use.
router.get('/series', requireField, async (req, res) => {
  v.assert(v.str(req.query.device_id, 'device_id', { required: true, max: 64 }));
  res.json(await invoices.series(req.user, req.query.device_id));
});

// A field user moves their own series to this phone (they confirm the old one
// has synced). Body: { device_id }.
router.post('/series/claim', requireField, async (req, res) => {
  v.assert(v.str(req.body.device_id, 'device_id', { required: true, max: 64 }));
  await invoices.claimSeries(req.user, req.body.device_id);
  res.json({ success: true, message: 'Numbers moved to this phone' });
});

// Admin: free an SO's series for another phone. Body: { employee_id }.
router.post('/series/release', requireRole('admin'), async (req, res) => {
  v.assert(v.id(req.body.employee_id, 'employee_id', { required: true }));
  await invoices.releaseSeries(req.user, Number(req.body.employee_id));
  res.json({ success: true, message: 'Van series released' });
});

// Query: from, to (YYYY-MM-DD), shop_id, employee_id, region_id, status, q (number
// or shop), limit + offset (a page; without limit the newest 1000). Employees see their own.
router.get('/', async (req, res) => {
  const q = req.query;
  v.assert(
    v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE),
    v.id(q.shop_id, 'shop_id'), v.id(q.employee_id, 'employee_id'), v.id(q.region_id, 'region_id'),
    v.oneOf(q.status, 'status', ['active', 'cancelled']), v.str(q.q, 'q', { max: 100 }),
    v.int(q.limit, 'limit', { min: 1, max: 100 }), v.int(q.offset, 'offset', { min: 0, max: 1000000 }),
  );
  const n = val => (v.isBlank(val) ? null : Number(val));
  res.json(await invoices.list(req.user, {
    from: v.blankToNull(q.from), to: v.blankToNull(q.to), shop_id: n(q.shop_id), employee_id: n(q.employee_id),
    region_id: n(q.region_id), status: v.blankToNull(q.status), search: v.blankToNull(q.q),
    limit: n(q.limit), offset: n(q.offset),
  }));
});

router.get('/:id', async (req, res) => {
  res.json(await invoices.get(req.user, v.idParam(req.params.id, 'invoice_id')));
});

// Office: invoice a booked order (admin). Body: { order_id, lines?:
// [{ order_item_id, quantity, loose_qty, price }], supply_type?, charges? }.
router.post('/', requireRole('admin'), async (req, res) => {
  const b = req.body;
  const lines = b.lines;
  v.assert(
    v.id(b.order_id, 'order_id', { required: true }),
    v.oneOf(b.supply_type, 'supply_type', ['B2B', 'B2C']),
    lines !== undefined && v.arr(lines, 'lines', { min: 1, max: 200 }),
    ...(Array.isArray(lines) ? lines.flatMap((l, i) => [
      v.id(l && l.order_item_id, `lines[${i}].order_item_id`, { required: true }),
      v.int(l && l.quantity, `lines[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(l && l.loose_qty, `lines[${i}].loose_qty`, { min: 0, max: 1000000 }),
      v.money(l && l.price, `lines[${i}].price`),
    ]) : []),
  );
  const invoiceId = await invoices.createFromOrder(req.user, {
    order_id: Number(b.order_id),
    supply_type: v.blankToNull(b.supply_type),
    charges: charges(b.charges),
    lines: Array.isArray(lines) ? lines.map(l => ({
      order_item_id: Number(l.order_item_id), quantity: Number(l.quantity), loose_qty: num0(l.loose_qty),
      price: v.isBlank(l.price) ? undefined : Number(l.price),
    })) : undefined,
  });
  res.status(201).json({ success: true, invoice_id: invoiceId, message: 'Invoice created' });
});

// Van sale at the shop (SOs and admins in Field work), offline safe on
// client_invoice_id. The number comes from the device's series.
router.post('/van', requireField, async (req, res) => {
  const b = req.body;
  // With order_id: the SO's own booked order, invoiced from its lines at delivery.
  if (b.order_id != null) {
    v.assert(
      v.clientId(b.client_invoice_id, 'client_invoice_id', { required: true }),
      v.str(b.invoice_no, 'invoice_no', { required: true, max: 16 }),
      v.str(b.invoice_date, 'invoice_date', { required: true, ...DATE }),
      v.str(b.device_id, 'device_id', { max: 64 }),
      v.id(b.order_id, 'order_id', { required: true }),
      v.money(b.client_total, 'client_total'),
    );
    const ageDays = (Date.now() - Date.parse(`${b.invoice_date}T00:00:00+05:30`)) / 864e5;
    v.assert((ageDays > 31 || ageDays < -1) && 'invoice_date must be within the last 30 days');
    const r = await invoices.createVanFromOrder(req.user, {
      client_invoice_id: b.client_invoice_id, invoice_no: b.invoice_no, invoice_date: b.invoice_date,
      device_id: v.blankToNull(b.device_id), order_id: Number(b.order_id),
      client_total: v.isBlank(b.client_total) ? null : Number(b.client_total),
    });
    return res.status(r.created ? 201 : 200).json({
      success: true, invoice_id: r.invoiceId, total: r.total, total_mismatch: r.totalMismatch,
      message: r.created ? 'Invoice saved' : 'Invoice already saved',
    });
  }
  const items = b.items;
  v.assert(
    v.clientId(b.client_invoice_id, 'client_invoice_id', { required: true }),
    v.str(b.invoice_no, 'invoice_no', { required: true, max: 16 }),
    v.str(b.invoice_date, 'invoice_date', { required: true, ...DATE }),
    v.str(b.sold_at, 'sold_at', { max: 40 }),
    v.str(b.device_id, 'device_id', { max: 64 }),
    v.id(b.shop_id, 'shop_id', { required: true }),
    v.num(b.discount_pct, 'discount_pct', { min: 0, max: 100, decimals: 2 }),
    v.money(b.discount_amount, 'discount_amount'),
    oneDiscount(b, 'invoice'),
    v.str(b.notes, 'notes', { max: 500 }),
    v.money(b.client_total, 'client_total'),
    v.int(b.price_list_id, 'price_list_id', { min: 0, max: 2147483647 }), // as on an order (lib/orderInput.js)
    // The SO's booked orders whose held items this sale delivers.
    v.arr(b.close_order_ids ?? [], 'close_order_ids', { max: 20 }),
    ...(Array.isArray(b.close_order_ids)
      ? b.close_order_ids.map((id, i) => v.id(id, `close_order_ids[${i}]`, { required: true })) : []),
    v.arr(items, 'items', { min: 1, max: 200 }),
    ...(Array.isArray(items) ? items.flatMap((it, i) => [
      v.id(it.product_id, `items[${i}].product_id`, { required: true }),
      v.id(it.sub_item_id, `items[${i}].sub_item_id`),
      v.int(it.quantity, `items[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(it.loose_qty, `items[${i}].loose_qty`, { min: 0, max: 1000000 }),
      num0(it.quantity) === 0 && num0(it.loose_qty) === 0 && `items[${i}]: quantity is required`,
      v.money(it.price, `items[${i}].price`, { required: true }),
      v.num(it.discount_pct, `items[${i}].discount_pct`, { min: 0, max: 100, decimals: 2 }),
      v.money(it.discount_amount, `items[${i}].discount_amount`),
      oneDiscount(it, `items[${i}]`),
      // The rate the SO printed; checked against the GST slabs.
      v.oneOf(it.tax_rate, `items[${i}].tax_rate`, GST_RATES),
      v.str(it.hsn_code, `items[${i}].hsn_code`, { pattern: /^(\d{4}|\d{6}|\d{8})$/, patternMsg: 'HSN code must be 4, 6 or 8 digits' }),
    ]) : []),
  );
  // The invoice date may be up to 30 days old (offline) and not in the future.
  const ageDays = (Date.now() - Date.parse(`${b.invoice_date}T00:00:00+05:30`)) / 864e5;
  v.assert((ageDays > 31 || ageDays < -1) && 'invoice_date must be within the last 30 days');
  const r = await invoices.createVanSale(req.user, {
    client_invoice_id: b.client_invoice_id, invoice_no: b.invoice_no, invoice_date: b.invoice_date,
    sold_at: v.blankToNull(b.sold_at), device_id: v.blankToNull(b.device_id), shop_id: Number(b.shop_id),
    discount_pct: num0(b.discount_pct), discount_amount: num0(b.discount_amount), notes: v.blankToNull(b.notes),
    client_total: v.isBlank(b.client_total) ? null : Number(b.client_total),
    price_list_id: v.isBlank(b.price_list_id) ? null : Number(b.price_list_id),
    close_order_ids: [...new Set((b.close_order_ids ?? []).map(Number))],
    items: items.map(it => ({
      product_id: Number(it.product_id), sub_item_id: v.isBlank(it.sub_item_id) ? null : Number(it.sub_item_id),
      quantity: Number(it.quantity), loose_qty: num0(it.loose_qty), price: Number(it.price),
      discount_pct: num0(it.discount_pct), discount_amount: num0(it.discount_amount),
      tax_rate: v.isBlank(it.tax_rate) ? null : Number(it.tax_rate), hsn_code: v.blankToNull(it.hsn_code),
    })),
  });
  res.status(r.created ? 201 : 200).json({
    success: true, invoice_id: r.invoiceId, total: r.total, total_mismatch: r.totalMismatch,
    message: r.created ? 'Invoice saved' : 'Invoice already saved',
  });
});

// Admin. Body: { reason }. Keeps the number.
router.post('/:id/cancel', requireRole('admin'), async (req, res) => {
  const id = v.idParam(req.params.id, 'invoice_id');
  v.assert(v.str(req.body.reason, 'reason', { required: true, max: 200 }));
  await invoices.cancel(req.user, id, req.body.reason.trim());
  res.json({ success: true, message: 'Invoice cancelled' });
});

router.post('/:id/printed', async (req, res) => {
  await invoices.markPrinted(req.user, v.idParam(req.params.id, 'invoice_id'));
  res.json({ success: true });
});

module.exports = router;
