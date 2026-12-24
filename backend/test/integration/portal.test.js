// The shop's ordering link and quotations (FEATURE_PLAN.md Phase 8).
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');

const SHOP_MOBILE = '9000000008'; // a demo number in test/setup.js
let id;
let admin;
let emp;
let token;
let shop; // the shop's portal session
const q = sql => getPool().then(p => p.request().query(sql));

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const placeOrder = (quantity = 2) => request(app).post('/api/portal/orders').set(bearer(shop))
  .send({ items: [{ sub_item_id: id.subA, quantity }], notes: 'Before Friday' });

test('the link: off until the company turns it on; the OTP goes to the shop\'s own mobile', async () => {
  const off = await request(app).post(`/api/shops/${id.shopA}/portal-link`).set(bearer(admin.accessToken));
  assert.equal(off.status, 403);
  assert.equal(off.body.code, 'PORTAL_OFF');
  await request(app).put('/api/settings').set(bearer(admin.accessToken)).send({ portal_enabled: true }).expect(200);
  await request(app).post(`/api/shops/${id.shopA}/portal-link`).set(bearer(emp.accessToken)).expect(403);

  const link = (await request(app).post(`/api/shops/${id.shopA}/portal-link`).set(bearer(admin.accessToken)).expect(200)).body;
  token = link.url.split('/s/')[1];
  assert.match(token, /^[A-Za-z0-9]{16}$/);
  await request(app).get(`/s/${token}`).expect(200).expect('Content-Type', /html/);
  await request(app).get('/s/AAAAAAAAAAAAAAAA').expect(404);

  const noMobile = await request(app).post('/api/portal/otp/send').send({ token });
  assert.equal(noMobile.status, 409);
  assert.equal(noMobile.body.code, 'SHOP_NO_MOBILE');
  await q(`UPDATE dbo.shop_details SET mobile_no = '${SHOP_MOBILE}' WHERE shop_id = ${id.shopA}`);
  const sent = (await request(app).post('/api/portal/otp/send').send({ token }).expect(200)).body;
  assert.equal(sent.mobile, '******0008');

  await request(app).post('/api/portal/otp/verify').send({ token, otp: '000000' }).expect(400);
  await request(app).post('/api/portal/otp/send').send({ token }).expect(200);
  shop = (await request(app).post('/api/portal/otp/verify').send({ token, otp: '123456' }).expect(200)).body.access_token;

  // A portal session is not an app session, and the other way round.
  await request(app).get('/api/orders/mine').set(bearer(shop)).expect(401);
  await request(app).get('/api/portal/me').set(bearer(admin.accessToken)).expect(401);
  assert.equal((await request(app).get('/api/portal/me').set(bearer(shop)).expect(200)).body.shop_name, 'Shop A');
});

test('the shop orders at its own prices; the admin accepts it into an SO\'s order', async () => {
  const cat = (await request(app).get('/api/portal/catalogue').set(bearer(shop)).expect(200)).body;
  assert.equal(cat.length, 1);
  assert.equal(cat[0].units[0].price, 100);

  // Another company's unit is not orderable here.
  const other = (await q("SELECT ps.sub_item_id AS id FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id WHERE p.company_id = 'C00002'")).recordset[0].id;
  await request(app).post('/api/portal/orders').set(bearer(shop)).send({ items: [{ sub_item_id: other, quantity: 1 }] }).expect(404);

  const placed = (await placeOrder().expect(201)).body;
  assert.equal(placed.total, 200);
  const queue = (await request(app).get('/api/portal-orders').set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(queue.length, 1);
  assert.deepEqual(queue[0].staff.map(s => s.emp_id), [id.empA]);
  assert.equal(queue[0].items[0].product_name, 'Tea');
  await request(app).get('/api/portal-orders').set(bearer(emp.accessToken)).expect(403);

  const ok = (await request(app).post(`/api/portal-orders/${placed.portal_order_id}/accept`).set(bearer(admin.accessToken)).send({}).expect(200)).body;
  const o = (await q(`SELECT employee_id, source, total_price FROM order_book.orders WHERE order_id = ${ok.order_id}`)).recordset[0];
  assert.deepEqual([o.employee_id, o.source, Number(o.total_price)], [id.empA, 'portal', 200]);
  const again = await request(app).post(`/api/portal-orders/${placed.portal_order_id}/accept`).set(bearer(admin.accessToken)).send({});
  assert.equal(again.status, 409);

  const mine = (await request(app).get('/api/portal/orders').set(bearer(shop)).expect(200)).body;
  assert.equal(mine[0].status, 'accepted');
  assert.equal(mine[0].order_status, 'booked');

  const second = (await placeOrder(1).expect(201)).body;
  await request(app).post(`/api/portal-orders/${second.portal_order_id}/reject`).set(bearer(admin.accessToken))
    .send({ reason: 'Out of stock' }).expect(200);
  const third = (await placeOrder(1).expect(201)).body;
  await request(app).post(`/api/portal/orders/${third.portal_order_id}/cancel`).set(bearer(shop)).expect(200);
  const after3 = (await request(app).get('/api/portal/orders').set(bearer(shop))).body;
  assert.deepEqual(after3.map(x => x.status), ['cancelled', 'rejected', 'accepted']);
  assert.equal(after3[1].reject_reason, 'Out of stock');

  const acct = (await request(app).get('/api/portal/account').set(bearer(shop)).expect(200)).body;
  assert.ok('balance' in acct && Array.isArray(acct.invoices));
});

test('a new link ends the old sessions', async () => {
  await request(app).post(`/api/shops/${id.shopA}/portal-link`).set(bearer(admin.accessToken)).expect(200);
  const ended = await request(app).get('/api/portal/me').set(bearer(shop));
  assert.equal(ended.status, 401);
  assert.equal(ended.body.code, 'PORTAL_SESSION');
  await request(app).get(`/s/${token}`).expect(404);
});

test('quotations: numbered, shared as a page, converted once into an order', async () => {
  const body = { shop_id: id.shopA, employee_id: id.empA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 3, price: 100 }] };
  const made = (await request(app).post('/api/quotations').set(bearer(admin.accessToken)).send(body).expect(201)).body;
  assert.match(made.quotation_no, /^QT\/\d{2}\/0001$/);
  assert.equal(made.total, 300);
  const page = await request(app).get(`/q/${made.url.split('/q/')[1]}`).expect(200);
  assert.match(page.text, /Quotation/);

  const seen = (await request(app).get('/api/quotations').set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(seen.length, 1);
  assert.equal(seen[0].lines[0].product_name, 'Tea');

  const conv = await request(app).post(`/api/quotations/${made.quotation_id}/convert`).set(bearer(emp.accessToken)).expect(201);
  const o = (await q(`SELECT source, total_price FROM order_book.orders WHERE order_id = ${conv.body.order_id}`)).recordset[0];
  assert.deepEqual([o.source, Number(o.total_price)], ['quotation', 300]);
  const twice = await request(app).post(`/api/quotations/${made.quotation_id}/convert`).set(bearer(emp.accessToken)).expect(200);
  assert.equal(twice.body.order_id, conv.body.order_id);
  await request(app).post(`/api/quotations/${made.quotation_id}/cancel`).set(bearer(admin.accessToken)).expect(409);

  const past = await request(app).post('/api/quotations').set(bearer(admin.accessToken)).send({ ...body, valid_until: '2020-01-01' });
  assert.equal(past.status, 400);
});
