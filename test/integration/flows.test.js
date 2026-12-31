// Core business flows against a real database.
const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');

let id;
let admin;
let emp;
before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

describe('orders', () => {
  test('server recomputes totals, snapshots labels, and replays idempotently', async () => {
    const body = {
      localOrderId: '3f0b8a8e-0000-4000-8000-000000000001',
      shop_id: id.shopA,
      total_price: 1, // ignored
      items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 3, price: 19.99, total_price: 1 }],
    };
    const first = await request(app).post('/api/orders').set(bearer(emp.accessToken)).send(body).expect(201);
    const again = await request(app).post('/api/orders').set(bearer(emp.accessToken)).send(body).expect(200);
    assert.equal(again.body.order_id, first.body.order_id);

    const pool = await getPool();
    const r = await pool.request().input('id', first.body.order_id).query(`
      SELECT o.total_price, oi.total_price AS line, oi.product_name, oi.measuring_unit,
             (SELECT COUNT(*) FROM order_book.orders WHERE client_order_id = '${body.localOrderId}') AS n
      FROM order_book.orders o JOIN order_book.order_items oi ON oi.order_id = o.order_id WHERE o.order_id = @id`);
    assert.equal(r.recordset[0].n, 1);
    assert.equal(Number(r.recordset[0].total_price), 59.97);
    assert.equal(Number(r.recordset[0].line), 59.97);
    assert.equal(r.recordset[0].product_name, 'Tea');
    assert.equal(r.recordset[0].measuring_unit, 'g');
  });

  test('validation rejects bad lines', async () => {
    const bad = await request(app).post('/api/orders').set(bearer(emp.accessToken))
      .send({ shop_id: id.shopA, items: [{ product_id: id.productA, quantity: 0, price: 5 }] }).expect(400);
    assert.match(bad.body.error, /quantity/);
    await request(app).post('/api/orders').set(bearer(emp.accessToken)).send({ shop_id: id.shopA, items: [] }).expect(400);
  });

  test('lists and delivery', async () => {
    const mine = await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).expect(200);
    assert.equal(mine.body.length, 1);
    assert.equal(mine.body[0].items[0].product_name, 'Tea');
    const all = await request(app).get('/api/orders').set(bearer(admin.accessToken)).expect(200);
    assert.equal(all.body.length, 1);
    const orderId = all.body[0].order_id;
    await request(app).post('/api/orders/deliver').set(bearer(emp.accessToken))
      .send([{ order_id: orderId, delivered_on: '2026-12-01T00:00:00.000Z' }]).expect(200);
    const after = await request(app).get('/api/orders').set(bearer(admin.accessToken));
    assert.equal(after.body[0].is_delivered, 1);
    await request(app).post('/api/orders/deliver').set(bearer(emp.accessToken))
      .send([{ order_id: 999999, delivered_on: '2026-12-01' }]).expect(404);
  });

  test('source: phone from the app for a call order, else field; the server-only ones are refused', async () => {
    const place = source => request(app).post('/api/orders').set(bearer(emp.accessToken))
      .send({ shop_id: id.shopA, source, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 10 }] });
    const phone = (await place('phone').expect(201)).body.order_id;
    const field = (await place(undefined).expect(201)).body.order_id;
    await place('portal').expect(400);
    const mine = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body;
    assert.equal(mine.find(o => o.order_id === phone).source, 'phone');
    assert.equal(mine.find(o => o.order_id === field).source, 'field');
  });

  test('deleting the last product unit keeps the order readable', async () => {
    await request(app).delete('/api/products/subtypes').set(bearer(admin.accessToken)).send([id.subA]).expect(200);
    const products = await request(app).get('/api/products').set(bearer(admin.accessToken)).expect(200);
    assert.equal(products.body.length, 0, 'product deactivated');
    const all = await request(app).get('/api/orders').set(bearer(admin.accessToken));
    assert.equal(all.body[0].items[0].product_name, 'Tea');
  });
});

describe('attendance and visits', () => {
  test('check-in twice, visit (idempotent), check-out', async () => {
    const pt = { latitude: 15.86, longitude: 73.63 };
    const a = await request(app).post('/api/attendance/check-in').set(bearer(emp.accessToken)).send(pt).expect(200);
    assert.equal(a.body.message, 'Checked in successfully');
    const b = await request(app).post('/api/attendance/check-in').set(bearer(emp.accessToken)).send(pt).expect(200);
    assert.equal(b.body.message, 'Already checked in');

    const visit = { localId: 'v-1', shop_id: id.shopA, lat: 15.87, lng: 73.64 };
    const v1 = await request(app).post('/api/visits').set(bearer(emp.accessToken)).send(visit).expect(201);
    const v2 = await request(app).post('/api/visits').set(bearer(emp.accessToken)).send(visit).expect(200);
    assert.equal(v2.body.location_id, v1.body.location_id);

    const out = await request(app).post('/api/attendance/check-out').set(bearer(emp.accessToken)).send(pt).expect(200);
    assert.equal(out.body.message, 'Checked out successfully');
    const today = await request(app).get('/api/attendance/today').set(bearer(emp.accessToken)).expect(200);
    assert.equal(today.body[0].checkin_status, 0);

    const report = await request(app).get('/api/attendance/report').set(bearer(admin.accessToken)).expect(200);
    assert.ok(report.body.some(r => r.emp_id === id.empA && r.total_working_days === 1));
    const routes = await request(app).get(`/api/employees/${id.empA}/visits`).set(bearer(admin.accessToken)).expect(200);
    assert.equal(routes.body.length, 1);
    assert.equal(routes.body[0].shops.length, 1);
  });

  test('bad coordinates are rejected', async () => {
    await request(app).post('/api/attendance/check-in').set(bearer(emp.accessToken)).send({ latitude: 200, longitude: 0 }).expect(400);
  });
});

describe('master data', () => {
  test('regions: create, update, refuse delete while in use', async () => {
    const r = await request(app).post('/api/regions').set(bearer(admin.accessToken)).send({ region_name: 'East', pincode: '416516' }).expect(201);
    await request(app).put(`/api/regions/${r.body.region_id}`).set(bearer(admin.accessToken)).send({ region_name: 'East 2' }).expect(200);
    await request(app).delete(`/api/regions/${r.body.region_id}`).set(bearer(admin.accessToken)).expect(200);
    const regions = await request(app).get('/api/regions').set(bearer(admin.accessToken)).expect(200);
    const north = regions.body.find(x => x.region_name === 'North');
    const inUse = await request(app).delete(`/api/regions/${north.region_id}`).set(bearer(admin.accessToken)).expect(409);
    assert.equal(inUse.body.code, 'REGION_IN_USE');
  });

  test('employees: create, duplicate mobile, self-edit cannot change role', async () => {
    const created = await request(app).post('/api/employees').set(bearer(admin.accessToken))
      .send({ emp_name: 'New Rep', emp_mobile: '9111111111', role_id: 3 }).expect(201);
    await request(app).post('/api/employees').set(bearer(admin.accessToken))
      .send({ emp_name: 'Dup', emp_mobile: '9111111111', role_id: 2 }).expect(409);
    await request(app).put(`/api/employees/${id.empA}`).set(bearer(emp.accessToken))
      .send({ emp_name: 'Esha Renamed', role_id: 3 }).expect(200);
    const me = await request(app).get('/api/employees/me').set(bearer(emp.accessToken)).expect(200);
    assert.equal(me.body[0].emp_name, 'Esha Renamed');
    assert.equal(me.body[0].role_id, 2);
    assert.ok(created.body.emp_id);
  });

  test('admins: owner manages managers; owner cannot be removed', async () => {
    const m = await request(app).post('/api/admins').set(bearer(admin.accessToken))
      .send({ admin_name: 'Manager', mobile_no: '9222222222' }).expect(201);
    const list = await request(app).get('/api/admins').set(bearer(admin.accessToken)).expect(200);
    assert.equal(list.body.length, 1);
    await request(app).delete(`/api/admins/${m.body.admin_id}`).set(bearer(admin.accessToken)).expect(200);
    const me = await request(app).get('/api/admins/me').set(bearer(admin.accessToken)).expect(200);
    await request(app).delete(`/api/admins/${me.body[0].admin_id}`).set(bearer(admin.accessToken)).expect(403);
  });

  test('subscription gate: disabled company can read but not write', async () => {
    const sa = await request(app).post('/api/superadmin/login').send({ username: 'superadmin', password: 'test-password' });
    const cookie = sa.headers['set-cookie'][0];
    await request(app).post('/api/superadmin/companies/C00001/paid').set('Cookie', cookie).send({ is_paid: 0 }).expect(200);
    await request(app).get('/api/regions').set(bearer(admin.accessToken)).expect(200);
    const w = await request(app).post('/api/regions').set(bearer(admin.accessToken)).send({ region_name: 'West' }).expect(403);
    assert.equal(w.body.code, 'SUBSCRIPTION_INACTIVE');
    await request(app).post('/api/superadmin/companies/C00001/payments').set('Cookie', cookie)
      .send({ payment_amount: 999, payment_date: '2026-12-19' }).expect(201);
    await request(app).post('/api/regions').set(bearer(admin.accessToken)).send({ region_name: 'West' }).expect(201);
  });
});

test('health reports the database', async () => {
  const res = await request(app).get('/api/health').expect(200);
  assert.equal(res.body.status, 'ok');
});

describe('shops', () => {
  test('offline create replays idempotently; employees can remove shops', async () => {
    const form = r => r.field('shop_name', 'Corner Store').field('type', '1').field('localId', 'shop-local-1');
    const first = await form(request(app).post('/api/shops').set(bearer(emp.accessToken))).expect(201);
    const again = await form(request(app).post('/api/shops').set(bearer(emp.accessToken))).expect(200);
    assert.equal(again.body.shop_id, first.body.shop_id);
    await request(app).delete(`/api/shops/${first.body.shop_id}`).set(bearer(emp.accessToken)).expect(200);
    await request(app).delete(`/api/shops/${first.body.shop_id}`).set(bearer(emp.accessToken)).expect(404);
  });
});

describe('SO vs ASM outlet types', () => {
  test('SO works with shops only, ASM with distributors only; admins with both', async () => {
    const regions = await request(app).get('/api/regions').set(bearer(admin.accessToken)).expect(200);
    const north = regions.body.find(r => r.region_name === 'North').region_id;
    const shopForm = (r, type, name) => r.field('shop_name', name).field('type', String(type)).field('region_id', String(north));

    // Admin may create either type.
    const dist = await shopForm(request(app).post('/api/shops').set(bearer(admin.accessToken)), 2, 'Depot').expect(201);
    const distId = dist.body.shop_id;

    // SO (role 2): no distributors.
    await shopForm(request(app).post('/api/shops').set(bearer(emp.accessToken)), 2, 'Nope').expect(403);
    await request(app).get(`/api/shops/by-region?region_id=${north}&type=2`).set(bearer(emp.accessToken)).expect(403);
    const soList = await request(app).get(`/api/shops/by-region?region_id=${north}`).set(bearer(emp.accessToken)).expect(200);
    assert.ok(soList.body.length > 0 && soList.body.every(s => s.type === 1));
    await request(app).post('/api/orders').set(bearer(emp.accessToken))
      .send({ shop_id: distId, items: [{ product_id: id.productA, quantity: 1, price: 5 }] }).expect(403);
    await request(app).post('/api/visits').set(bearer(emp.accessToken)).send({ shop_id: distId, lat: 15, lng: 73 }).expect(403);
    await request(app).delete(`/api/shops/${distId}`).set(bearer(emp.accessToken)).expect(403);

    // ASM (role 3): distributors yes, shops no.
    await request(app).post('/api/employees').set(bearer(admin.accessToken))
      .send({ emp_name: 'Asha ASM', emp_mobile: MOBILES.newUser, role_id: 3, region_id: north }).expect(201);
    const asm = await login(MOBILES.newUser);
    const asmList = await request(app).get(`/api/shops/by-region?region_id=${north}`).set(bearer(asm.accessToken)).expect(200);
    assert.ok(asmList.body.some(s => s.shop_id === distId) && asmList.body.every(s => s.type === 2));
    await request(app).post('/api/visits').set(bearer(asm.accessToken)).send({ shop_id: distId, lat: 15, lng: 73 }).expect(201);
    await request(app).post('/api/orders').set(bearer(asm.accessToken))
      .send({ shop_id: id.shopA, items: [{ product_id: id.productA, quantity: 1, price: 5 }] }).expect(403);
    await shopForm(request(app).post('/api/shops').set(bearer(asm.accessToken)), 1, 'Nope').expect(403);
  });
});

describe('live location while punched in', () => {
  test('pings are kept only during a check-in and the admin sees the latest one', async () => {
    const pt = { latitude: 15.86, longitude: 73.63 };
    const ping = (lat, mins) => ({ latitude: lat, longitude: 73.7, accuracy: 12.5,
      recorded_at: new Date(Date.now() - mins * 60000).toISOString() });

    // Off duty: nothing is stored and the app is told to stop.
    await request(app).post('/api/attendance/check-out').set(bearer(emp.accessToken)).send(pt);
    const off = await request(app).post('/api/attendance/track').set(bearer(emp.accessToken))
      .send({ points: [ping(15.9, 0)] }).expect(200);
    assert.deepEqual(off.body, { tracking: false, accepted: 0 });

    await request(app).post('/api/attendance/check-in').set(bearer(emp.accessToken)).send(pt).expect(200);
    let live = await request(app).get('/api/attendance/live').set(bearer(admin.accessToken)).expect(200);
    let me = live.body.find(e => e.emp_id === id.empA);
    assert.equal(me.source, 'check_in');

    // An offline batch: one point predates the check-in and is dropped.
    const on = await request(app).post('/api/attendance/track').set(bearer(emp.accessToken))
      .send({ points: [ping(15.1, 600), ping(15.91, -0.1), ping(15.92, -0.2)] }).expect(200);
    assert.deepEqual(on.body, { tracking: true, accepted: 2 });

    live = await request(app).get('/api/attendance/live').set(bearer(admin.accessToken)).expect(200);
    me = live.body.find(e => e.emp_id === id.empA);
    assert.equal(me.source, 'tracking');
    assert.equal(Number(me.latitude), 15.92);
    assert.ok(live.body.every(e => e.emp_id !== id.empB), 'other companies never appear');

    // Validation and roles.
    await request(app).post('/api/attendance/track').set(bearer(emp.accessToken)).send({ points: [] }).expect(400);
    await request(app).post('/api/attendance/track').set(bearer(emp.accessToken))
      .send({ points: [{ latitude: 200, longitude: 0 }] }).expect(400);
    await request(app).get('/api/attendance/live').set(bearer(emp.accessToken)).expect(403);
    // An admin tracks as their own field account, which is not punched in.
    const adminOff = await request(app).post('/api/attendance/track').set(bearer(admin.accessToken))
      .send({ points: [ping(15, 0)] }).expect(200);
    assert.equal(adminOff.body.tracking, false);

    // Check-out still works with pings in the route; the employee leaves the live list.
    await request(app).post('/api/attendance/check-out').set(bearer(emp.accessToken)).send(pt).expect(200);
    live = await request(app).get('/api/attendance/live').set(bearer(admin.accessToken)).expect(200);
    assert.ok(live.body.every(e => e.emp_id !== id.empA));
  });
});

describe('admin field work', () => {
  test('an admin checks in, visits and orders under their own name, at shops and distributors', async () => {
    const pt = { latitude: 15.86, longitude: 73.63 };
    const me = await request(app).get('/api/employees/me').set(bearer(admin.accessToken)).expect(200);
    const fieldId = me.body[0].emp_id;
    assert.equal(me.body[0].emp_name, 'Asha Admin');
    const again = await request(app).get('/api/employees/me').set(bearer(admin.accessToken)).expect(200);
    assert.equal(again.body[0].emp_id, fieldId, 'one field account per admin');

    await request(app).post('/api/attendance/check-in').set(bearer(admin.accessToken)).send(pt).expect(200);
    const pool = await getPool();
    const depot = (await pool.request().query("SELECT shop_id FROM dbo.shop_details WHERE type = 2 AND company_id = 'C00001'")).recordset[0].shop_id;
    for (const shop of [id.shopA, depot]) {
      await request(app).post('/api/visits').set(bearer(admin.accessToken)).send({ shop_id: shop, lat: 15, lng: 73 }).expect(201);
      await request(app).post('/api/orders').set(bearer(admin.accessToken))
        .send({ shop_id: shop, employee_id: fieldId, items: [{ product_id: id.productA, quantity: 1, price: 5 }] }).expect(201);
    }
    const mine = await request(app).get('/api/orders/mine').set(bearer(admin.accessToken)).expect(200);
    assert.equal(mine.body.length, 2);
    assert.ok(mine.body.every(o => o.emp_name === 'Asha Admin'));
    await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken))
      .send([{ order_id: mine.body[0].order_id, delivered_on: '2026-12-01' }]).expect(200);

    const live = await request(app).get('/api/attendance/live').set(bearer(admin.accessToken)).expect(200);
    assert.ok(live.body.some(e => e.emp_id === fieldId));
    await request(app).post('/api/attendance/check-out').set(bearer(admin.accessToken)).send(pt).expect(200);

    // Not listed as staff, and the field account cannot sign in on its own.
    const staff = await request(app).get('/api/employees').set(bearer(admin.accessToken)).expect(200);
    assert.ok(staff.body.every(e => e.emp_id !== fieldId));
    const r = await pool.request().input('id', fieldId).query('SELECT emp_mobile FROM dbo.employee_login WHERE emp_id = @id');
    assert.equal(r.recordset[0].emp_mobile, null);
  });
});
