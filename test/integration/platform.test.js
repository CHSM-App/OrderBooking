// Inbox, plans, account deletion, terms, last seen (FEATURE_PLAN.md Phase 7).
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { forgetAll } = require('../../src/middleware/auth');

let id;
let admin;
let emp;
const q = sql => getPool().then(p => p.request().query(sql));

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const order = () => request(app).post('/api/orders').set(bearer(emp.accessToken))
  .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }] });

test('a new order lands in the admins\' inbox; delivery by the admin in the SO\'s', async () => {
  const o = (await order().expect(201)).body;
  const inbox = (await request(app).get('/api/notifications').set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(inbox[0].type, 'order.new');
  assert.equal(inbox[0].ref_id, o.order_id);
  assert.equal((await request(app).get('/api/notifications').set(bearer(emp.accessToken))).body.length, 0, 'not for the SO');

  await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken))
    .send([{ order_id: o.order_id, delivered_on: '2026-12-24 10:00:00' }]).expect(200);
  const mine = (await request(app).get('/api/notifications').set(bearer(emp.accessToken))).body;
  assert.equal(mine[0].type, 'order.delivered');

  await request(app).post('/api/notifications/read').set(bearer(admin.accessToken)).send({}).expect(200);
  assert.equal((await request(app).get('/api/notifications?unread=1').set(bearer(admin.accessToken))).body.length, 0);
});

test('plans: staff limit, van sales gate, an ended trial blocks writes but not reads', async () => {
  await q("UPDATE order_book.company SET max_field_staff = 1 WHERE company_id = 'C00001'");
  const add = await request(app).post('/api/employees').set(bearer(admin.accessToken))
    .send({ emp_name: 'New SO', emp_mobile: '9000000077', role_id: 2 });
  assert.equal(add.status, 409);
  assert.equal(add.body.code, 'PLAN_STAFF_LIMIT');

  await q("UPDATE order_book.company SET allow_van_sales = 0, invoicing_enabled = 1 WHERE company_id = 'C00001'");
  const van = await request(app).put('/api/settings').set(bearer(admin.accessToken)).send({ van_sales_enabled: true });
  assert.equal(van.status, 403);
  assert.equal(van.body.code, 'PLAN_NO_VAN_SALES');

  await q("UPDATE order_book.company SET trial_ends_at = '2020-01-01', is_paid = NULL WHERE company_id = 'C00001'");
  forgetAll();
  const blocked = await order();
  assert.equal(blocked.status, 403);
  assert.equal(blocked.body.code, 'SUBSCRIPTION_INACTIVE');
  await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).expect(200);
  await request(app).post('/api/account/terms/accept').set(bearer(emp.accessToken)).send({}).expect(200);
  await q("UPDATE order_book.company SET trial_ends_at = NULL, max_field_staff = NULL WHERE company_id = 'C00001'");
  forgetAll();
});

test('terms, account deletion, last seen and the update gate', async () => {
  const t = (await request(app).get('/api/account/terms').set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(t.accepted, false);
  await request(app).post('/api/account/terms/accept').set(bearer(admin.accessToken)).send({}).expect(200);
  assert.equal((await request(app).get('/api/account/terms').set(bearer(admin.accessToken))).body.accepted, true);

  await request(app).post('/api/account/deletion').set(bearer(emp.accessToken)).send({ confirm: 'DELETE' }).expect(403);
  await request(app).post('/api/account/deletion').set(bearer(admin.accessToken)).send({ confirm: 'yes' }).expect(400);
  await request(app).post('/api/account/deletion').set(bearer(admin.accessToken)).send({ confirm: 'DELETE', reason: 'Closing' }).expect(201);
  await request(app).post('/api/account/deletion').set(bearer(admin.accessToken)).send({ confirm: 'DELETE' }).expect(409);
  assert.equal((await request(app).get('/api/account/deletion').set(bearer(admin.accessToken))).body.status, 'pending');
  await request(app).post('/api/account/deletion/cancel').set(bearer(admin.accessToken)).send({}).expect(200);

  await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).set('X-App-Version', '2.3.0').expect(200);
  await new Promise(r => setTimeout(r, 200)); // the last-seen write runs after the response
  const e = (await q(`SELECT app_version, last_active_at FROM dbo.employee_login WHERE emp_id = ${id.empA}`)).recordset[0];
  assert.equal(e.app_version, '2.3.0');
  assert.ok(e.last_active_at);

  const v = (await request(app).get('/api/app/version').expect(200)).body;
  assert.ok('minVersion' in v && 'latestVersion' in v);
});
