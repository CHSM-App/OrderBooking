// Stock, purchases and batches (FEATURE_PLAN.md Phase 5).
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { fyOf } = require('../../src/lib/numbering');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
const today = () => nowIst().toISOString().slice(0, 10);
const yy = () => String(fyOf(today())).padStart(2, '0');
const q = sql => getPool().then(p => p.request().query(sql));
const setCompany = sql => q(`UPDATE order_book.company SET ${sql} WHERE company_id = 'C00001'`);

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
  await setCompany('invoicing_enabled = 1');
});
after(close);

// Tea: 12 pieces a box, Rs.100 a box.
const stockOf = async () => (await request(app).get('/api/stock').set(bearer(admin.accessToken)).expect(200))
  .body.units.find(u => u.sub_item_id === id.subA).stock_qty;
const invoiceOrder = async boxes => {
  const order = (await request(app).post('/api/orders').set(bearer(emp.accessToken))
    .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: boxes, price: 100 }] })
    .expect(201)).body;
  return request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: order.order_id });
};
const adjust = body => request(app).post('/api/stock/adjust').set(bearer(admin.accessToken)).send({ sub_item_id: id.subA, ...body });
const purchase = (lines, extra = {}) => ({
  supplier_name: 'Wholesale Co', bill_no: 'W-1', bill_date: today(), itc_eligible: true, payment_status: 'unpaid',
  lines: lines.map(l => ({ sub_item_id: id.subA, rate: 60, tax_rate: 5, ...l })), ...extra,
});

test('with inventory off, nothing moves', async () => {
  assert.equal((await invoiceOrder(1)).status, 201);
  assert.equal(await stockOf(), null);
  assert.equal((await q('SELECT COUNT(*) AS n FROM order_book.stock_movements')).recordset[0].n, 0);
  await adjust({ mode: 'opening', qty: 30 }).expect(409, /Stock is off/);
});

test('invoices take stock; too little is refused; cancelling restores it; offline sales may go negative', async () => {
  await setCompany('inventory_enabled = 1');
  await adjust({ mode: 'opening', qty: 30 }).expect(200);
  await adjust({ mode: 'opening', qty: 10 }).expect(400, /already has stock/);
  assert.equal(await stockOf(), 30);

  const first = await invoiceOrder(2); // 24 pieces
  assert.equal(first.status, 201);
  assert.equal(await stockOf(), 6);
  const short = await invoiceOrder(1); // 12 more
  assert.equal(short.status, 409);
  assert.equal(short.body.code, 'STOCK_SHORT');
  assert.deepEqual(short.body.details.map(d => [d.available, d.needed]), [[6, 12]]);

  await request(app).post(`/api/invoices/${first.body.invoice_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'test' }).expect(200);
  assert.equal(await stockOf(), 30);

  // A van sale printed offline is never refused for stock.
  await setCompany('van_sales_enabled = 1');
  await request(app).get('/api/invoices/series?device_id=phone-1').set(bearer(emp.accessToken)).expect(200);
  await request(app).post('/api/invoices/van').set(bearer(emp.accessToken)).send({
    client_invoice_id: 'van-stock', invoice_no: `V${id.empA}/${yy()}/0001`, invoice_date: today(), device_id: 'phone-1',
    shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 3, price: 100 }],
  }).expect(201);
  assert.equal(await stockOf(), -6);
  const low = (await request(app).get('/api/stock/low').set(bearer(admin.accessToken)).expect(200)).body;
  assert.ok(low.some(u => u.sub_item_id === id.subA && u.stock_qty === -6), 'flagged');

  // Count back to a known figure; damage writes pieces off.
  await adjust({ mode: 'count', qty: 20, note: 'counted' }).expect(200);
  await adjust({ mode: 'damage', qty: 2 }).expect(200);
  assert.equal(await stockOf(), 18);
});

test('purchases bring stock in; an edit reverses then reapplies; a delete reverses', async () => {
  await setCompany('batch_tracking_enabled = 0');
  const before = await stockOf();
  // 5 boxes + 12 free pieces = 72 pieces.
  const p = await request(app).post('/api/purchases').set(bearer(admin.accessToken))
    .send(purchase([{ quantity: 5, free_qty: 12 }])).expect(201);
  assert.equal(await stockOf(), before + 72);
  await request(app).post('/api/purchases').set(bearer(admin.accessToken)).send(purchase([{ quantity: 1 }])).expect(409, /already entered/);

  await request(app).put(`/api/purchases/${p.body.purchase_id}`).set(bearer(admin.accessToken))
    .send(purchase([{ quantity: 4, free_qty: 0 }])).expect(200);
  assert.equal(await stockOf(), before + 48);
  const bill = (await request(app).get(`/api/purchases/${p.body.purchase_id}`).set(bearer(admin.accessToken))).body;
  assert.equal(Number(bill.total), 252, '4 boxes x 60 + 5% GST');

  await request(app).delete(`/api/purchases/${p.body.purchase_id}`).set(bearer(admin.accessToken)).expect(200);
  assert.equal(await stockOf(), before);
  await request(app).get('/api/purchases').set(bearer(emp.accessToken)).expect(403);
});

test('batches: first expiry first out, cost on the invoice, returns go back, sold batches lock the purchase', async () => {
  await setCompany('batch_tracking_enabled = 1');
  await adjust({ mode: 'count', qty: 0 }).expect(200);
  // Two lots: the later-bought one expires first, so it goes out first.
  await request(app).post('/api/purchases').set(bearer(admin.accessToken)).send(purchase(
    [{ quantity: 1, rate: 120, tax_rate: null, batch_no: 'LATE', expiry_date: '2030-12-31' }], { bill_no: 'B-1' })).expect(201);
  const soon = await request(app).post('/api/purchases').set(bearer(admin.accessToken)).send(purchase(
    [{ quantity: 1, rate: 60, tax_rate: null, batch_no: 'SOON', expiry_date: '2029-01-31' }], { bill_no: 'B-2' })).expect(201);
  assert.equal(await stockOf(), 24);

  const inv = await invoiceOrder(1);
  assert.equal(inv.status, 201);
  const item = (await request(app).get(`/api/invoices/${inv.body.invoice_id}`).set(bearer(admin.accessToken))).body.items[0];
  assert.match(item.batch_label, /^SOON exp 01\/29$/);
  assert.equal(Number(item.unit_cost), 5, 'Rs.60 a box of 12');
  const batches = (await request(app).get(`/api/stock/batches?sub_item_id=${id.subA}`).set(bearer(admin.accessToken))).body;
  assert.deepEqual(batches.map(b => [b.batch_no, b.qty_remaining]), [['LATE', 12]]);
  const expiring = (await request(app).get('/api/stock/batches?days=3650').set(bearer(admin.accessToken))).body;
  assert.ok(expiring.some(b => b.batch_no === 'LATE'));

  await request(app).put(`/api/purchases/${soon.body.purchase_id}`).set(bearer(admin.accessToken))
    .send(purchase([{ quantity: 2, rate: 60 }], { bill_no: 'B-2' })).expect(409, /already sold/);

  // A good return goes back into the batch it came from; cancelling the note takes it out again.
  const cn = await request(app).post('/api/credit-notes').set(bearer(admin.accessToken)).send({
    invoice_id: inv.body.invoice_id, reason: 'unsold', settle_mode: 'adjust',
    lines: [{ invoice_item_id: item.invoice_item_id, quantity: 0, loose_qty: 5, restock: true }],
  }).expect(201);
  assert.equal(await stockOf(), 17);
  const soonNow = (await request(app).get(`/api/stock/batches?sub_item_id=${id.subA}`).set(bearer(admin.accessToken))).body
    .find(b => b.batch_no === 'SOON');
  assert.equal(soonNow.qty_remaining, 5);
  await request(app).post(`/api/invoices/${inv.body.invoice_id}/cancel`).set(bearer(admin.accessToken))
    .send({ reason: 'x' }).expect(409, /credit note/);
  await request(app).post(`/api/credit-notes/${cn.body.cn_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'x' }).expect(200);
  assert.equal(await stockOf(), 12);

  // The day book adds up.
  const book = (await request(app).get(`/api/stock/movements?from=${today()}&to=${today()}&sub_item_id=${id.subA}`)
    .set(bearer(admin.accessToken)).expect(200)).body;
  const u = book.units[0];
  assert.equal(u.opening + u.qty_in - u.qty_out, u.closing);
  assert.equal(u.closing, 12);
});

test('van stock: loads come from the godown, van sales and returns move the van, what is left carries over', async () => {
  await setCompany('batch_tracking_enabled = 0');
  await adjust({ mode: 'count', qty: 60 }).expect(200);
  const vanMove = (mode, qty) => request(app).post(`/api/van-stock/${id.empA}`).set(bearer(admin.accessToken))
    .send({ mode, lines: [{ sub_item_id: id.subA, qty }] });
  const vanOf = async (date = today(), token = admin.accessToken) => (await request(app)
    .get(`/api/van-stock/${id.empA}?date=${date}`).set(bearer(token)).expect(200)).body.units.find(u => u.sub_item_id === id.subA);
  const unitOf = async () => {
    const u = (await request(app).get('/api/stock').set(bearer(admin.accessToken)).expect(200)).body.units.find(x => x.sub_item_id === id.subA);
    return [u.stock_qty, u.van_qty];
  };

  await vanMove('load', 61).expect(409, /godown/);
  await vanMove('load', 36).expect(200);
  assert.deepEqual(await unitOf(), [60, 36]);
  // The office sells from the godown only (24 there).
  assert.equal((await invoiceOrder(3)).status, 409);

  // A van sale leaves the van and the total; the SO's catalogue shows the van.
  const saleId = (await request(app).post('/api/invoices/van').set(bearer(emp.accessToken)).send({
    client_invoice_id: 'van-load-1', invoice_no: `V${id.empA}/${yy()}/0002`, invoice_date: today(), device_id: 'phone-1',
    shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }],
  }).expect(201)).body.invoice_id;
  assert.equal((await vanOf()).closing, 24);
  assert.deepEqual(await unitOf(), [48, 24]);
  const catalogue = (await request(app).get('/api/products').set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(Number(catalogue.flatMap(p => p.subtypes).find(s => s.sub_item_id === id.subA).stock_qty), 24);

  // A return at the shop goes onto the van; cancelling the note, or the sale, undoes it.
  const item = (await request(app).get(`/api/invoices/${saleId}`).set(bearer(admin.accessToken))).body.items[0];
  const cn = await request(app).post('/api/credit-notes').set(bearer(emp.accessToken)).send({
    client_cn_id: 'van-cn-1', cn_no: `C${id.empA}/${yy()}/0001`, cn_date: today(), invoice_id: saleId, device_id: 'phone-1',
    reason: 'unsold', settle_mode: 'adjust', lines: [{ invoice_item_id: item.invoice_item_id, quantity: 0, loose_qty: 2, restock: true }],
  }).expect(201);
  assert.equal((await vanOf()).closing, 26);
  await request(app).post(`/api/credit-notes/${cn.body.cn_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'x' }).expect(200);
  assert.equal((await vanOf()).closing, 24);
  await request(app).post(`/api/invoices/${saleId}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'x' }).expect(200);
  assert.deepEqual(await unitOf(), [60, 36]);

  // Unload goes back to the godown; a van count corrects the van and the total.
  await vanMove('unload', 37).expect(400, /only 36/);
  await vanMove('unload', 6).expect(200);
  assert.deepEqual(await unitOf(), [60, 30]);
  await vanMove('count', 28).expect(200);
  assert.deepEqual(await unitOf(), [58, 28]);
  // A godown count keeps the van's share in the total.
  await adjust({ mode: 'count', qty: 30 }).expect(200);
  assert.deepEqual(await unitOf(), [58, 28]);

  // The day adds up, and what is left opens the next day (the SO reads their own van).
  const day = await vanOf();
  assert.deepEqual([day.opening, day.qty_in, day.qty_out, day.closing], [0, 50, 22, 28]);
  const tomorrow = new Date(Date.parse(`${today()}T00:00:00Z`) + 864e5).toISOString().slice(0, 10);
  const next = await vanOf(tomorrow, emp.accessToken);
  assert.deepEqual([next.opening, next.qty_in, next.qty_out, next.closing], [28, 0, 0, 28]);

  const vans = (await request(app).get('/api/van-stock').set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(vans.map(v => [v.employee_id, v.units, v.last_load]), [[id.empA, 1, today()]]);
  await request(app).get('/api/van-stock').set(bearer(emp.accessToken)).expect(403);
  await vanMove('load', 0).expect(400);
});

test('van stock only: with the godown off, vans still load, sell and count; the company stock never moves', async () => {
  await setCompany('inventory_enabled = 0');
  // Never stocked in the godown: it can still go on a van.
  await q(`UPDATE dbo.product_subitems SET stock_qty = NULL WHERE sub_item_id = ${id.subA}`);
  const vanMove = (mode, qty) => request(app).post(`/api/van-stock/${id.empA}`).set(bearer(admin.accessToken))
    .send({ mode, lines: [{ sub_item_id: id.subA, qty }] });
  const vanOf = async () => (await request(app).get(`/api/van-stock/${id.empA}`).set(bearer(admin.accessToken)).expect(200))
    .body.units.find(u => u.sub_item_id === id.subA).closing;
  const moved = async () => (await q('SELECT COUNT(*) AS n FROM order_book.stock_movements')).recordset[0].n;
  const unitQty = async () => (await q(`SELECT stock_qty FROM dbo.product_subitems WHERE sub_item_id = ${id.subA}`)).recordset[0].stock_qty;
  const shown = async token => (await request(app).get('/api/products').set(bearer(token)).expect(200)).body
    .flatMap(p => p.subtypes).find(s => s.sub_item_id === id.subA).stock_qty;
  const left = await vanOf(); // what the test above left on the van
  const before = await moved();

  // No godown to take from: any quantity loads.
  await vanMove('load', 100).expect(200);
  assert.equal(await vanOf(), left + 100);
  // The SO sees their van; nobody sees a godown figure.
  assert.equal(Number(await shown(emp.accessToken)), left + 100);
  assert.equal(await shown(admin.accessToken), null);

  // A van sale leaves the van only (2 boxes = 24 pieces); an office invoice moves nothing.
  await request(app).post('/api/invoices/van').set(bearer(emp.accessToken)).send({
    client_invoice_id: 'van-only-1', invoice_no: `V${id.empA}/${yy()}/0003`, invoice_date: today(), device_id: 'phone-1',
    shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 2, price: 100 }],
  }).expect(201);
  assert.equal(await vanOf(), left + 100 - 24);
  assert.equal((await invoiceOrder(1)).status, 201);

  // Count and unload touch the van only.
  await vanMove('count', 50).expect(200);
  await vanMove('unload', 10).expect(200);
  assert.equal(await vanOf(), 40);
  assert.equal(await moved(), before);
  assert.equal(await unitQty(), null);

  // The SO keeps their own van too, never another's.
  const own = empId => request(app).post(`/api/van-stock/${empId}`).set(bearer(emp.accessToken))
    .send({ mode: 'load', lines: [{ sub_item_id: id.subA, qty: 5 }] });
  await own(id.empA).expect(200);
  assert.equal(await vanOf(), 45);
  await own(id.empB).expect(404);

  // Vans need van sales.
  await setCompany('van_sales_enabled = 0');
  await vanMove('load', 1).expect(409, /Van sales are off/);
  await setCompany('van_sales_enabled = 1');
});
