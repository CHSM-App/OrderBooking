// Distribution features (FEATURE_PLAN.md Phase 9): schemes, order approval,
// beats, targets, dispatch and distributor sales.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
let schemeOrder; // the order the schemes test placed (a % line and a free line)
const q = sql => getPool().then(p => p.request().query(sql));
const today = () => nowIst().toISOString().slice(0, 10);

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const order = (quantity = 10, price = 100) => request(app).post('/api/orders').set(bearer(emp.accessToken))
  .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity, price }] });
const lines = orderId => q(`SELECT price, list_price, quantity, discount_pct, scheme_id, total_price FROM order_book.order_items
  WHERE order_id = ${orderId} ORDER BY order_item_id`).then(r => r.recordset);

test('schemes: a % slab and free goods are applied by the server; the SO cannot change them', async () => {
  const pct = (await request(app).post('/api/schemes').set(bearer(admin.accessToken)).send({
    name: '2% on 10 boxes', kind: 'qty_pct', sub_item_id: id.subA, slabs: [{ min: 10, pct: 2 }], starts_on: '2026-01-01',
  }).expect(201)).body.scheme_id;
  const free = (await request(app).post('/api/schemes').set(bearer(admin.accessToken)).send({
    name: 'Buy 10 get 1', kind: 'free', sub_item_id: id.subA, buy_qty: 10, free_qty: 1, starts_on: '2026-01-01',
  }).expect(201)).body.scheme_id;
  await request(app).post('/api/schemes').set(bearer(admin.accessToken))
    .send({ name: 'Bad', kind: 'per_box', sub_item_id: id.subA, starts_on: '2026-01-01' }).expect(400);
  const live = (await request(app).get('/api/schemes/active').set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(live.schemes.length, 2);

  const o = (await request(app).post('/api/orders').set(bearer(emp.accessToken)).send({
    shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 10, price: 100, discount_pct: 50 }],
  }).expect(201)).body.order_id;
  schemeOrder = o;
  const l = await lines(o);
  assert.equal(l.length, 2);
  assert.deepEqual([Number(l[0].discount_pct), l[0].scheme_id, Number(l[0].total_price)], [2, pct, 980]);
  assert.deepEqual([Number(l[1].price), l[1].quantity, l[1].scheme_id, Number(l[1].total_price)], [0, 1, free, 0]);
  const unit = (await q(`SELECT price FROM dbo.product_subitems WHERE sub_item_id = ${id.subA}`)).recordset[0].price;
  assert.equal(Number(l[1].list_price), Number(unit), 'the free line keeps its rate for the bill');
  const total = (await q(`SELECT total_price FROM order_book.orders WHERE order_id = ${o}`)).recordset[0].total_price;
  assert.equal(Number(total), 980);

  await request(app).delete(`/api/schemes/${pct}`).set(bearer(admin.accessToken)).expect(200);
  await request(app).delete(`/api/schemes/${free}`).set(bearer(admin.accessToken)).expect(200);
  assert.equal((await lines((await order().expect(201)).body.order_id)).length, 1, 'switched off: no free line');
});

test('approval: over the amount waits, cannot be invoiced, and the admin decides', async () => {
  await request(app).put('/api/settings').set(bearer(admin.accessToken)).send({ approval_over_amount: 500, invoicing_enabled: true }).expect(200);
  const small = (await order(2).expect(201)).body.order_id;
  const big = (await order(10).expect(201)).body.order_id;
  const list = (await request(app).get('/api/orders').set(bearer(admin.accessToken))).body;
  assert.equal(list.find(x => x.order_id === small).status, 'booked');
  assert.equal(list.find(x => x.order_id === big).status, 'pending_approval');

  const blocked = await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: big });
  assert.equal(blocked.status, 409);
  assert.equal(blocked.body.code, 'APPROVAL_PENDING');
  await request(app).post(`/api/orders/${big}/approve`).set(bearer(emp.accessToken)).send({}).expect(403);
  await request(app).post(`/api/orders/${big}/approve`).set(bearer(admin.accessToken)).send({ note: 'OK' }).expect(200);
  await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: big }).expect(201);

  const other = (await order(10).expect(201)).body.order_id;
  await request(app).post(`/api/orders/${other}/reject`).set(bearer(admin.accessToken)).send({ reason: 'Too much' }).expect(200);
  const rejected = (await request(app).get('/api/orders').set(bearer(admin.accessToken))).body.find(x => x.order_id === other);
  assert.equal(rejected.status, 'cancelled');
  await request(app).post(`/api/orders/${other}/approve`).set(bearer(admin.accessToken)).send({}).expect(409);
  await request(app).put('/api/settings').set(bearer(admin.accessToken)).send({ approval_over_amount: '' }).expect(200);
});

test('beats and targets: today\'s round, the plan report, and achievement from invoices', async () => {
  await request(app).post('/api/beats').set(bearer(admin.accessToken))
    .send({ name: 'Monday market', employee_id: id.empA, weekdays: 127, shop_ids: [id.shopA] }).expect(201);
  const mine = (await request(app).get('/api/beats/today').set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(mine[0].shops[0].shop_id, id.shopA);
  assert.equal(mine[0].shops[0].ordered, true, 'orders were taken there today');
  const rep = (await request(app).get(`/api/reports/beats?from=${today()}&to=${today()}`).set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual([rep.rows[0].planned, rep.rows[0].productive], [1, 1]);

  const month = today().slice(0, 7);
  await request(app).put('/api/targets').set(bearer(admin.accessToken))
    .send({ employee_id: id.empA, month, value_target: 5000, products: [{ product_id: id.productA, pieces_target: 240 }] }).expect(200);
  const t = (await request(app).get(`/api/targets/mine?month=${month}`).set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(t.source, 'invoices');
  assert.equal(t.value_target, 5000);
  assert.equal(t.value, 1000, 'the one invoice (10 boxes x Rs.100)');
  assert.equal(t.products[0].pieces, 120);
});

test('dispatch: load sheet, a short delivery makes a credit note, a refusal cancels the invoice', async () => {
  const a = (await order(3).expect(201)).body.order_id;
  const b = (await order(2).expect(201)).body.order_id;
  const ia = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: a }).expect(201)).body.invoice_id;
  const ib = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: b }).expect(201)).body.invoice_id;
  const d = (await request(app).post('/api/dispatches').set(bearer(admin.accessToken))
    .send({ dispatch_date: today(), vehicle_no: 'mh07ab1234', employee_id: id.empA, invoice_ids: [ia, ib] }).expect(201)).body.dispatch_id;
  await request(app).post('/api/dispatches').set(bearer(admin.accessToken))
    .send({ dispatch_date: today(), invoice_ids: [ia] }).expect(409);

  const sheet = (await request(app).get(`/api/dispatches/${d}`).set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(sheet.vehicle_no, 'MH07AB1234');
  assert.deepEqual([sheet.load_sheet[0].boxes, sheet.load_sheet[0].loose], [5, 0]);

  const item = sheet.invoices.find(i => i.invoice_id === ia).items[0].invoice_item_id;
  const part = (await request(app).post(`/api/dispatches/${d}/invoices/${ia}/deliver`).set(bearer(emp.accessToken))
    .send({ status: 'partial', returns: [{ invoice_item_id: item, quantity: 1 }], note: 'One box damaged' }).expect(200)).body;
  assert.ok(part.cn_id);
  const delivered = (await q(`SELECT is_delivered FROM order_book.orders WHERE order_id = ${a}`)).recordset[0].is_delivered;
  assert.equal(delivered, 1);
  await request(app).post(`/api/dispatches/${d}/invoices/${ia}/deliver`).set(bearer(emp.accessToken)).send({ status: 'delivered' }).expect(409);

  await request(app).post(`/api/dispatches/${d}/invoices/${ib}/deliver`).set(bearer(emp.accessToken)).send({ status: 'refused' }).expect(200);
  const inv = (await q(`SELECT status FROM order_book.invoices WHERE invoice_id = ${ib}`)).recordset[0].status;
  assert.equal(inv, 'cancelled');
  await request(app).post(`/api/dispatches/${d}/close`).set(bearer(emp.accessToken)).send({}).expect(403);
  await request(app).post(`/api/dispatches/${d}/close`).set(bearer(admin.accessToken)).send({}).expect(200);
});

test('distributor sales: shops grouped by the distributor that supplies them', async () => {
  const r = await q(`INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type)
    OUTPUT inserted.shop_id SELECT N'Dist A', region_id, company_id, 0, 2 FROM dbo.shop_details WHERE shop_id = ${id.shopA}`);
  const dist = r.recordset[0].shop_id;
  const shop = (await request(app).get(`/api/shops`).set(bearer(admin.accessToken))).body.find(s => s.shop_id === id.shopA);
  await request(app).put(`/api/shops/${id.shopA}`).set(bearer(admin.accessToken))
    .send({ shop_name: shop.shop_name, region_id: shop.region_id, distributor_id: id.shopA }).expect(400);
  await request(app).put(`/api/shops/${id.shopA}`).set(bearer(admin.accessToken))
    .send({ shop_name: shop.shop_name, region_id: shop.region_id, distributor_id: dist }).expect(200);
  const rep = (await request(app).get('/api/reports/distributors').set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(rep.rows[0].distributor_id, dist);
  assert.equal(rep.rows[0].distributor_name, 'Dist A');
  await request(app).get('/api/reports/distributors').set(bearer(emp.accessToken)).expect(403);
});

test('schemes on the bill: each line names its scheme, a free one prints its offer (switched off since)', async () => {
  const invId = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: schemeOrder }).expect(201)).body.invoice_id;
  const inv = (await request(app).get(`/api/invoices/${invId}`).set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(inv.items.map(i => i.scheme_name), ['2% on 10 boxes', 'Buy 10 get 1']);
  const page = (await request(app).get(`/i/${inv.receipt_token}`).expect(200)).text;
  assert.match(page, /<small>Offer: Buy 10 get 1<\/small>/);
  assert.match(page, />FREE</);
});
