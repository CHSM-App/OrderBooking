// Field feedback (Dec 2026): SOs edit shop details (not credit), names are
// stored Title Case, and future orders carry a delivery date the admin or
// the SO can change, listed per day for the phone's reminders and pushed at 9 am.
const { test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const axios = require('axios');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const config = require('../../src/config');
const { close, getPool } = require('../../src/db');
const { deliveriesToday } = require('../../src/jobs');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
const q = sql => getPool().then(p => p.request().query(sql));
const day = offset => new Date(nowIst().getTime() + offset * 86400000).toISOString().slice(0, 10);

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

test('an SO edits a shop\'s details; credit, price list and region stay the admin\'s', async () => {
  await q(`UPDATE dbo.shop_details SET credit_limit = 500, opening_balance = 25 WHERE shop_id = ${id.shopA}`);
  await request(app).put(`/api/shops/${id.shopA}`).set(bearer(emp.accessToken)).send({
    shop_name: 'new name kirana', owner_name: 'ramesh kumar', fssai_no: '12345678901234',
    credit_limit: 999999, opening_balance: 0, region_id: null,
  }).expect(200);
  const s = (await q(`SELECT shop_name, owner_name, fssai_no, credit_limit, opening_balance, region_id
    FROM dbo.shop_details WHERE shop_id = ${id.shopA}`)).recordset[0];
  assert.equal(s.shop_name, 'New Name Kirana');
  assert.equal(s.owner_name, 'Ramesh Kumar');
  assert.equal(s.fssai_no, '12345678901234');
  assert.equal(Number(s.credit_limit), 500);
  assert.equal(Number(s.opening_balance), 25);
  assert.ok(s.region_id, 'region kept');

  await request(app).put(`/api/shops/${id.shopB}`).set(bearer(emp.accessToken)).send({ shop_name: 'X' }).expect(404);
  await request(app).put(`/api/shops/${id.shopA}`).set(bearer(emp.accessToken))
    .send({ shop_name: 'Shop A', fssai_no: '1234567890' }).expect(400, /14 digits/);
});

test('delivery date: booked with the order, changed later, listed per day', async () => {
  const book = (localOrderId, delivery_date, token = emp.accessToken) => request(app).post('/api/orders').set(bearer(token))
    .send({ shop_id: id.shopA, localOrderId, delivery_date, employee_id: id.empA,
      items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }] });
  const a = (await book('dd-1', day(1)).expect(201)).body.order_id;
  await book('dd-2', day(1)).expect(201);
  await book('dd-3', null).expect(201);
  await book('dd-4', '02-01-2027').expect(400, /YYYY-MM-DD/);

  const mine = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).expect(200)).body;
  assert.equal(mine.find(o => o.localOrderId === 'dd-1').delivery_date, day(1));
  assert.equal(mine.find(o => o.localOrderId === 'dd-3').delivery_date, null);

  // The SO moves one a day on; the admin clears another's date.
  await request(app).post(`/api/orders/${a}/delivery-date`).set(bearer(emp.accessToken)).send({ delivery_date: day(2) }).expect(200);
  const days = (await request(app).get('/api/orders/delivery-days').set(bearer(emp.accessToken)).expect(200)).body;
  assert.deepEqual(days.map(d => [d.delivery_date, d.orders]), [[day(1), 1], [day(2), 1]]);
  assert.match(days[0].shops, /Shop A|New Name Kirana/);
  const b = mine.find(o => o.localOrderId === 'dd-2').order_id;
  await request(app).post(`/api/orders/${b}/delivery-date`).set(bearer(admin.accessToken)).send({ delivery_date: null }).expect(200);
  assert.equal((await request(app).get('/api/orders/delivery-days').set(bearer(admin.accessToken)).expect(200)).body.length, 1);

  // Not another SO's order, and not once delivered.
  const other = (await q(`INSERT INTO dbo.employee_login (emp_name, emp_mobile, role_id, region_id, company_id, active_status, joining_date)
    OUTPUT inserted.emp_id SELECT N'Other SO', '9000000007', 2, region_id, company_id, 0, '2026-01-01' FROM dbo.employee_login WHERE emp_id = ${id.empA}`))
    .recordset[0].emp_id;
  const theirs = (await request(app).post('/api/orders').set(bearer(admin.accessToken))
    .send({ shop_id: id.shopA, employee_id: other, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }] })
    .expect(201)).body.order_id;
  await request(app).post(`/api/orders/${theirs}/delivery-date`).set(bearer(emp.accessToken)).send({ delivery_date: day(1) }).expect(404);
  await request(app).post('/api/orders/deliver').set(bearer(emp.accessToken)).send([{ order_id: a, delivered_on: `${day(0)} 10:00:00` }]).expect(200);
  const late = await request(app).post(`/api/orders/${a}/delivery-date`).set(bearer(emp.accessToken)).send({ delivery_date: day(3) }).expect(409);
  assert.equal(late.body.code, 'ORDER_NOT_OPEN');
});

test('9 am: the SO and the admins get today\'s deliveries in the inbox and as a push', async () => {
  const register = (token, t) => request(app).post('/api/notifications/token').set(bearer(t)).send({ token });
  assert.deepEqual((await register('emp-phone', emp.accessToken).expect(200)).body, { push: false });
  await register('admin-phone', admin.accessToken).expect(200);
  await register('gone-phone', emp.accessToken).expect(200);
  await register('bad token!', emp.accessToken).expect(400);
  // A phone that signs in as someone else moves to them.
  await register('shared-phone', emp.accessToken).expect(200);
  await register('shared-phone', admin.accessToken).expect(200);
  for (const n of [1, 2]) {
    await request(app).post('/api/orders').set(bearer(emp.accessToken)).send({ shop_id: id.shopA, localOrderId: `today-${n}`,
      delivery_date: day(0), employee_id: id.empA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }] })
      .expect(201);
  }

  const { privateKey } = require('crypto').generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs8', format: 'pem' } });
  config.firebase = { project_id: 'rp-test', client_email: 'push@rp-test.iam.gserviceaccount.com', private_key: privateKey };
  let sent = [];
  mock.method(axios, 'post', async (url, body) => {
    if (url.includes('oauth2')) return { data: { access_token: 't', expires_in: 3599 } };
    sent.push(`${body.message.token}: ${body.message.notification.title}`);
    if (body.message.token === 'gone-phone') throw Object.assign(new Error('404'), { response: { status: 404 } });
    return { data: {} };
  });
  const until = async f => {
    for (const end = Date.now() + 5000; !(await f());) {
      if (Date.now() > end) throw new Error('timed out');
      await new Promise(r => setTimeout(r, 20));
    }
  };
  const tokens = async () => (await q('SELECT token FROM order_book.push_tokens ORDER BY token')).recordset.map(r => r.token);
  try {
    await deliveriesToday();
    await until(async () => sent.length === 4 && (await tokens()).length === 3);
    assert.deepEqual(sent.sort(), ['admin-phone: 2 deliveries today', 'emp-phone: 2 deliveries today',
      'gone-phone: 2 deliveries today', 'shared-phone: 2 deliveries today']);
    assert.deepEqual(await tokens(), ['admin-phone', 'emp-phone', 'shared-phone'], 'FCM\'s dead token is forgotten');
    for (const t of [emp, admin]) {
      const inbox = (await request(app).get('/api/notifications').set(bearer(t.accessToken)).expect(200)).body;
      const row = inbox.find(n => n.type === 'delivery.today');
      assert.equal(row.title, '2 deliveries today');
      assert.match(row.body, /Shop A|New Name Kirana/);
    }

    // A disabled SO's phone gets nothing.
    await q(`UPDATE dbo.employee_login SET active_status = 1 WHERE emp_id = ${id.empA}`);
    sent = [];
    await deliveriesToday();
    await until(() => sent.length === 2);
    await new Promise(r => setTimeout(r, 100));
    assert.deepEqual(sent.sort(), ['admin-phone: 2 deliveries today', 'shared-phone: 2 deliveries today']);
  } finally {
    config.firebase = null;
    mock.restoreAll();
    await q(`UPDATE dbo.employee_login SET active_status = 0 WHERE emp_id = ${id.empA}`);
  }
});
