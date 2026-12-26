// Edge cases from TEST_PROMPT.md §4: orders, attendance and tracking, visits,
// master data and uploads. Only what flows/security.test.js do not cover.
// { todo: 'BUG-nn' } marks a known failure from docs/test-report-2026-12-21.md.
const { describe, test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const axios = require('axios');
const pino = require('pino');
const { app, request, reset, ids, bearer } = require('./helpers');
const { getPool, close } = require('../../src/db');
const config = require('../../src/config');
const tokens = require('../../src/lib/tokens');
const uploads = require('../../src/lib/uploads');
const { logger } = require('../../src/logger');
const attendance = require('../../src/services/attendance');

const q = async (text, inputs = {}) => {
  const r = (await getPool()).request();
  for (const [k, v] of Object.entries(inputs)) r.input(k, v);
  return (await r.query(text)).recordset;
};
const tokenFor = (kind, id, company_id, role_id) => bearer(tokens.signAccess({ kind, id, role_id, company_id }));
const PNG = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fea7d6a4a50000000049454e44ae426082', 'hex');
const PDF = Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
const countFiles = folder => {
  const dir = path.join(uploads.ROOT, folder, 'C00001');
  return fs.existsSync(dir) ? fs.readdirSync(dir).length : 0;
};
const IST_MS = 330 * 60 * 1000;

let id;
let owner;
let so;
let so2;
let soB;
const order = (who, body) => request(app).post('/api/orders').set(who).send(body);
const line = (extra = {}) => ({ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 10, ...extra });

before(async () => {
  await reset();
  id = await ids();
  await q(`DECLARE @rA INT = (SELECT region_id FROM dbo.region WHERE company_id = 'C00001');
    INSERT INTO dbo.employee_login (emp_name, emp_mobile, role_id, region_id, company_id, active_status, joining_date)
      VALUES (N'Sonu SO', '9000000006', 2, @rA, 'C00001', 0, '2026-01-01'), (N'Idle Ira', '9000000008', 2, @rA, 'C00001', 0, '2026-01-01');`);
  id.so2 = (await q("SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '9000000006'"))[0].id;
  id.idle = (await q("SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '9000000008'"))[0].id;
  id.ownerA = (await q("SELECT admin_id AS id FROM dbo.admin_login WHERE company_id = 'C00001'"))[0].id;
  id.regionA = (await q("SELECT region_id AS id FROM dbo.region WHERE company_id = 'C00001'"))[0].id;
  owner = tokenFor('admin', id.ownerA, 'C00001', 1);
  so = tokenFor('employee', id.empA, 'C00001', 2);
  so2 = tokenFor('employee', id.so2, 'C00001', 2);
  soB = tokenFor('employee', id.empB, 'C00002', 2);
});
after(close);

describe('§4.1 orders', () => {
  test('money is exact in paise: 0.1 x 3 = 0.30, 19.99 x 7 = 139.93, ten 0.1 lines = 1.00', async () => {
    const items = [line({ price: 0.1, quantity: 3 }), line({ price: 19.99, quantity: 7 }), ...Array(10).fill(line({ price: 0.1 }))];
    const res = await order(so, { shop_id: id.shopA, items, total_price: 999 }).expect(201);
    const rows = await q('SELECT o.total_price AS t, oi.total_price AS l FROM order_book.orders o JOIN order_book.order_items oi ON oi.order_id = o.order_id WHERE o.order_id = @id ORDER BY oi.order_item_id', { id: res.body.order_id });
    assert.equal(Number(rows[0].t), 141.23);
    assert.deepEqual(rows.slice(0, 2).map(r => Number(r.l)), [0.3, 139.93]);
  });

  test('validation: every bad line, id and shape -> 400', async () => {
    const bad = [
      { shop_id: id.shopA, items: Array(201).fill(line()) },
      ...[-1, 1.5, 1000001, 'abc', null].map(quantity => ({ shop_id: id.shopA, items: [line({ quantity })] })),
      ...[-0.01, 0.001, 'abc', 'NaN', 'Infinity', 1e9, null].map(price => ({ shop_id: id.shopA, items: [line({ price })] })),
      { items: [line()] },
      ...[0, -1, 2147483648, '1; DROP TABLE orders'].map(product_id => ({ shop_id: id.shopA, items: [line({ product_id })] })),
      { shop_id: id.shopA, items: 'x' },
      { shop_id: '1; DROP TABLE orders', items: [line()] },
    ];
    for (const body of bad) {
      const res = await order(so, body);
      assert.equal(res.status, 400, JSON.stringify(body).slice(0, 120));
    }
    await order(so, { shop_id: id.shopA, items: [line({ quantity: '2', price: '5.50' })] }).expect(201); // numeric strings are fine
  });

  test('a total that overflows DECIMAL(10,2) -> 400 and nothing written', { todo: 'BUG-02' }, async () => {
    const before = (await q('SELECT COUNT(*) AS n FROM order_book.orders'))[0].n;
    const one = await order(so, { shop_id: id.shopA, items: [line({ quantity: 1000000, price: 99999999.99 })] });
    const many = await order(so, { shop_id: id.shopA, items: Array(200).fill(line({ price: 99999999.99 })) });
    assert.equal((await q('SELECT COUNT(*) AS n FROM order_book.orders'))[0].n, before, 'no order written');
    assert.equal(one.status, 400);
    assert.equal(many.status, 400);
  });

  test("a sub-item of another product -> 404; duplicate lines are kept as two lines", async () => {
    const p = await request(app).post('/api/products').set(owner)
      .send({ product_name: 'Sugar', subtypes: [{ measuring_unit: 'kg', available_unit: 1, price: 40 }] }).expect(201);
    const sugarSub = (await q('SELECT sub_item_id AS id FROM dbo.product_subitems WHERE product_id = @p', { p: p.body.product_id }))[0].id;
    await order(so, { shop_id: id.shopA, items: [line({ sub_item_id: sugarSub })] }).expect(404);
    await order(so, { shop_id: id.shopA, items: [line({ sub_item_id: null })] }).expect(201);
    const dup = await order(so, { shop_id: id.shopA, items: [line(), line()] }).expect(201);
    assert.equal((await q('SELECT COUNT(*) AS n FROM order_book.order_items WHERE order_id = @id', { id: dup.body.order_id }))[0].n, 2);
  });

  test('a failing 3rd line leaves no order and no lines behind', async () => {
    const count = async () => (await q('SELECT (SELECT COUNT(*) FROM order_book.orders) AS o, (SELECT COUNT(*) FROM order_book.order_items) AS i'))[0];
    const before = await count();
    await order(so, { shop_id: id.shopA, items: [line(), line(), line({ sub_item_id: 999999 })] }).expect(404);
    assert.deepEqual(await count(), before);
  });

  test('renaming a product later does not change past orders (snapshot)', async () => {
    const o = await order(so, { shop_id: id.shopA, items: [line()] }).expect(201);
    await request(app).post('/api/products').set(owner).send({ product_id: id.productA, product_name: 'Green Tea' }).expect(200);
    const all = await request(app).get('/api/orders').set(owner).expect(200);
    assert.equal(all.body.find(x => x.order_id === o.body.order_id).items[0].product_name, 'Tea');
    await request(app).post('/api/products').set(owner).send({ product_id: id.productA, product_name: 'Tea' }).expect(200);
  });

  test('10 parallel copies of one offline order create exactly one order', async () => {
    const body = { shop_id: id.shopA, localOrderId: 'par-0001', items: [line()] };
    const res = await Promise.all(Array.from({ length: 10 }, () => order(so, body)));
    assert.ok(res.every(r => r.status === 200 || r.status === 201), res.map(r => r.status).join());
    assert.equal(new Set(res.map(r => r.body.order_id)).size, 1);
    assert.equal(res.filter(r => r.status === 201).length, 1);
    assert.equal((await q("SELECT COUNT(*) AS n FROM order_book.orders WHERE client_order_id = 'par-0001'"))[0].n, 1);
  });

  test('another company may reuse a localOrderId; bad localOrderIds -> 400', async () => {
    const a = await order(so, { shop_id: id.shopA, localOrderId: 'shared-1', items: [line()] }).expect(201);
    const b = await order(soB, { shop_id: id.shopB, localOrderId: 'shared-1', items: [{ product_id: id.productB, quantity: 1, price: 1 }] }).expect(201);
    assert.notEqual(a.body.order_id, b.body.order_id);
    for (const localOrderId of ['x'.repeat(65), 'a b', '../x', 'ünï', 'a/b']) {
      await order(so, { shop_id: id.shopA, localOrderId, items: [line()] }).expect(400);
    }
  });

  test("another employee's localOrderId never returns the colleague's order", { todo: 'BUG-03' }, async () => {
    const a = await order(so, { shop_id: id.shopA, localOrderId: 'colleague-1', items: [line()] }).expect(201);
    const b = await order(so2, { shop_id: id.shopA, localOrderId: 'colleague-1', items: [line({ quantity: 5 })] });
    assert.notEqual(b.body.order_id, a.body.order_id);
  });

  test('admin order without employee_id -> 400', async () => {
    const res = await order(owner, { shop_id: id.shopA, items: [line()] }).expect(400);
    assert.match(res.body.error, /employee_id/);
  });

  test('order_date: Z, +05:30 and zone-less IST all store the same wall time; garbage, 1970 and far future fall back to now', async () => {
    const t = new Date(Date.now() - 3600 * 1000);
    t.setUTCMilliseconds(0);
    const wall = new Date(t.getTime() + IST_MS);
    const plain = wall.toISOString().slice(0, 19);
    const stored = async order_date => {
      const r = await order(so, { shop_id: id.shopA, order_date, items: [line()] }).expect(201);
      return (await q('SELECT order_date FROM order_book.orders WHERE order_id = @id', { id: r.body.order_id }))[0].order_date.getTime();
    };
    for (const d of [t.toISOString(), `${plain}+05:30`, plain]) {
      assert.ok(Math.abs(await stored(d) - wall.getTime()) < 5, d);
    }
    for (const d of ['garbage', '1970-01-01T00:00:00Z', '2999-01-01T00:00:00Z', undefined]) {
      assert.ok(Math.abs(await stored(d) - (Date.now() + IST_MS)) < 60000, String(d));
    }
  });

  test('/orders/mine is the India calendar month (1 minute before the 1st is out, 1 minute after is in), plus older open orders', async () => {
    const nowWall = new Date(Date.now() + IST_MS);
    const monthStart = Date.UTC(nowWall.getUTCFullYear(), nowWall.getUTCMonth(), 1);
    for (const [ms, tag, delivered] of [[monthStart - 60000, 'before', 1], [monthStart + 60000, 'after', 1], [monthStart - 60000, 'open', 0]]) {
      await q(`INSERT INTO order_book.orders (employee_id, shop_id, order_date, total_price, company_id, is_delivered, client_order_id)
               VALUES (@e, @s, @d, 1, 'C00001', @del, @c);
               INSERT INTO order_book.order_items (order_id, product_id, quantity, price, total_price) VALUES (SCOPE_IDENTITY(), @p, 1, 1, 1);`,
      { e: id.so2, s: id.shopA, d: new Date(ms), del: delivered, c: `month-${tag}`, p: id.productA });
    }
    const mine = await request(app).get('/api/orders/mine').set(so2).expect(200);
    assert.deepEqual(mine.body.map(o => o.localOrderId).filter(x => x && x.startsWith('month-')).sort(), ['month-after', 'month-open']);
  });

  test('delivery: bad lists and dates -> 400; someone else\'s order -> 404; a bad last entry rolls back the batch', async () => {
    const o1 = (await order(so, { shop_id: id.shopA, items: [line()] }).expect(201)).body.order_id;
    const deliver = (who, list) => request(app).post('/api/orders/deliver').set(who).send(list);
    for (const list of [[], Array(501).fill({ order_id: o1, delivered_on: '2026-12-01' }), [{ order_id: o1, delivered_on: 'garbage' }],
      [{ order_id: o1, delivered_on: '' }], [{ order_id: o1 }], [null]]) {
      assert.equal((await deliver(so, list)).status, 400, JSON.stringify(list).slice(0, 60));
    }
    await deliver(so2, [{ order_id: o1, delivered_on: '2026-12-01' }]).expect(404);
    await deliver(so, [{ order_id: o1, delivered_on: '2026-12-01' }, { order_id: 999999, delivered_on: '2026-12-01' }]).expect(404);
    assert.equal((await q('SELECT is_delivered FROM order_book.orders WHERE order_id = @id', { id: o1 }))[0].is_delivered, 0);
    // Delivering again overwrites delivered_on (documented behaviour).
    await deliver(so, [{ order_id: o1, delivered_on: '2026-12-01' }]).expect(200);
    await deliver(so, [{ order_id: o1, delivered_on: '2026-12-05' }]).expect(200);
    const d = (await q('SELECT delivered_on FROM order_book.orders WHERE order_id = @id', { id: o1 }))[0].delivered_on;
    assert.equal(d.toISOString().slice(0, 10), '2026-12-05');
  });

  test('delivery dates with and without a zone store the same India wall time', { todo: 'BUG-08' }, async () => {
    const o1 = (await order(so, { shop_id: id.shopA, items: [line()] }).expect(201)).body.order_id;
    const o2 = (await order(so, { shop_id: id.shopA, items: [line()] }).expect(201)).body.order_id;
    await request(app).post('/api/orders/deliver').set(so)
      .send([{ order_id: o1, delivered_on: '2026-12-01T10:00:00' }, { order_id: o2, delivered_on: '2026-12-01T10:00:00+05:30' }]).expect(200);
    const rows = await q('SELECT order_id, delivered_on FROM order_book.orders WHERE order_id IN (@a, @b) ORDER BY order_id', { a: o1, b: o2 });
    assert.equal(rows[1].delivered_on.getTime(), rows[0].delivered_on.getTime());
  });

  test('a delivery date beyond year 9999 -> 400, not 500', { todo: 'BUG-08' }, async () => {
    const o1 = (await order(so, { shop_id: id.shopA, items: [line()] }).expect(201)).body.order_id;
    const res = await request(app).post('/api/orders/deliver').set(so).send([{ order_id: o1, delivered_on: '+010000-01-01T00:00:00Z' }]);
    assert.equal(res.status, 400);
  });
});

describe('§4.2 attendance and tracking', () => {
  const pt = { latitude: 15.86, longitude: 73.63 };
  const checkIn = (who, body = pt) => request(app).post('/api/attendance/check-in').set(who).send(body);
  const checkOut = (who, body = pt) => request(app).post('/api/attendance/check-out').set(who).send(body);
  const openRows = async empId => (await q('SELECT COUNT(*) AS n FROM dbo.employee_checkin WHERE emp_id = @e AND checkOut IS NULL', { e: empId }))[0].n;

  test('5 parallel check-ins leave exactly one open row and no errors', async () => {
    const res = await Promise.all(Array.from({ length: 5 }, () => checkIn(so2)));
    assert.deepEqual(res.map(r => r.status), [200, 200, 200, 200, 200]);
    assert.equal(res.filter(r => r.body.message === 'Checked in successfully').length, 1);
    assert.equal(await openRows(id.so2), 1);
    await checkOut(so2).expect(200);
  });

  test('check-out without a check-in, and twice -> success 0 "Not checked in"', async () => {
    const none = await checkOut(so2).expect(200);
    assert.deepEqual(none.body, { success: 0, message: 'Not checked in yet or already checked out' });
    await checkIn(so2).expect(200);
    assert.equal((await checkOut(so2).expect(200)).body.message, 'Checked out successfully');
    assert.equal((await checkOut(so2).expect(200)).body.message, 'Not checked in yet or already checked out');
  });

  test('coordinate bounds', async () => {
    for (const body of [{ latitude: 90.0000001, longitude: 0 }, { latitude: 0, longitude: -180.5 }, { latitude: 15 }, { latitude: 'abc', longitude: 1 }, {}]) {
      assert.equal((await checkIn(so2, body)).status, 400, JSON.stringify(body));
    }
    for (const body of [{ latitude: -90, longitude: 180 }, { latitude: '12.34', longitude: '73.5' }, { latitude: 0, longitude: 0 }]) {
      await checkIn(so2, body).expect(200);
      await checkOut(so2, body).expect(200);
    }
  });

  describe('Google Directions failing at check-out', () => {
    const KEY = 'AIzaTESTKEY-do-not-log-0123456789';
    let logged;
    let restore;
    before(() => {
      config.googleMapsKey = KEY;
      const get = mock.method(axios, 'get', async url => {
        throw new axios.AxiosError('timeout of 10000ms exceeded', 'ECONNABORTED', { url, method: 'get', headers: {} });
      });
      logged = [];
      const err = mock.method(logger, 'error', (obj, msg) => logged.push({ obj, msg }));
      restore = () => { get.mock.restore(); err.mock.restore(); config.googleMapsKey = ''; };
    });
    after(() => restore());

    test('check-out still succeeds, with no distance, and the failure is logged', async () => {
      await checkIn(so2).expect(200);
      const res = await checkOut(so2, { latitude: 15.9, longitude: 73.7 }).expect(200);
      assert.equal(res.body.message, 'Checked out successfully');
      const row = (await q('SELECT TOP 1 total_distance_km, polyline FROM dbo.employee_checkin WHERE emp_id = @e ORDER BY in_out_id DESC', { e: id.so2 }))[0];
      assert.equal(Number(row.total_distance_km), 0);
      assert.ok(logged.some(l => l.msg === 'route distance failed; checking out without distance'));
    });

    test('the logged error does not contain the Maps API key', { todo: 'BUG-04' }, () => {
      const entry = logged.find(l => l.msg === 'route distance failed; checking out without distance');
      const serialized = JSON.stringify(pino.stdSerializers.err(entry.obj.err));
      assert.ok(!serialized.includes(KEY), 'API key found in the log line');
    });
  });

  test('tracking: 101 points, bad accuracy -> 400; a future or garbage recorded_at is stored as server time', async () => {
    await checkIn(so2).expect(200);
    const p = (extra = {}) => ({ latitude: 15, longitude: 73, ...extra });
    const track = points => request(app).post('/api/attendance/track').set(so2).send({ points });
    await track(Array(101).fill(p())).expect(400);
    await track(Array(100).fill(p())).expect(200);
    for (const accuracy of [-1, 1e7, 'x']) await track([p({ accuracy })]).expect(400);
    await track([p({ accuracy: null })]).expect(200);
    await q('DELETE FROM dbo.employee_tracking WHERE emp_id = @e', { e: id.so2 });
    const future = new Date(Date.now() + 24 * 3600 * 1000).toISOString();
    const res = await track([p({ recorded_at: future }), p({ recorded_at: 'garbage' }), p({ recorded_at: '2099-12-21T10:00:00-08:00' })]).expect(200);
    assert.equal(res.body.accepted, 3);
    const rows = await q('SELECT recorded_at FROM dbo.employee_tracking WHERE emp_id = @e', { e: id.so2 });
    const nowWall = Date.now() + IST_MS;
    assert.equal(rows.filter(r => Math.abs(r.recorded_at.getTime() - nowWall) < 60000).length, 3);
    await checkOut(so2).expect(200);
  });

  test('autoCheckoutAll closes every open check-in', async () => {
    await checkIn(so2).expect(200);
    await checkIn(so).expect(200);
    const closed = await attendance.autoCheckoutAll();
    assert.ok(closed >= 2);
    assert.equal((await q('SELECT COUNT(*) AS n FROM dbo.employee_checkin WHERE checkOut IS NULL'))[0].n, 0);
  });

  test('clean-up job: expired tokens and OTPs older than a day, tracking older than 90 days (89 kept)', async () => {
    const cron = require('node-cron');
    const jobs = [];
    const m = mock.method(cron, 'schedule', (expr, fn) => jobs.push({ expr, fn }));
    try {
      require('../../src/jobs').start();
    } finally { m.mock.restore(); }
    const cleanup = jobs.find(j => j.expr === '15 3 * * *');
    const day = 24 * 3600 * 1000;
    const io = (await q('SELECT TOP 1 in_out_id AS id FROM dbo.employee_checkin WHERE emp_id = @e', { e: id.so2 }))[0].id;
    await q(`INSERT INTO dbo.refresh_tokens (user_kind, user_id, company_id, token_hash, family_id, expires_at) VALUES
               ('employee', @e, 'C00001', REPLICATE('a', 64), NEWID(), @old), ('employee', @e, 'C00001', REPLICATE('b', 64), NEWID(), @recent);
             INSERT INTO order_book.otp_verification (mobile_no, otp_hash, expires_at, attempts, is_verified, created_at) VALUES
               ('9111100001', 'x', @old, 0, 0, @old), ('9111100002', 'x', @recent, 0, 0, @recent);
             INSERT INTO dbo.employee_tracking (emp_id, company_id, in_out_id, latitude, longitude, recorded_at, created_at) VALUES
               (@e, 'C00001', @io, 1, 1, @d91, @d91), (@e, 'C00001', @io, 2, 2, @d89, @d89);`,
    { e: id.so2, io, old: new Date(Date.now() - 2 * day), recent: new Date(Date.now() - 3600 * 1000), d91: new Date(Date.now() - 91 * day), d89: new Date(Date.now() - 89 * day) });
    await cleanup.fn();
    const left = (await q(`SELECT
      (SELECT COUNT(*) FROM dbo.refresh_tokens WHERE token_hash IN (REPLICATE('a', 64), REPLICATE('b', 64))) AS rt,
      (SELECT COUNT(*) FROM order_book.otp_verification WHERE mobile_no IN ('9111100001', '9111100002')) AS otp,
      (SELECT COUNT(*) FROM dbo.employee_tracking WHERE latitude IN (1, 2) AND emp_id = @e) AS trk`, { e: id.so2 }))[0];
    assert.deepEqual(left, { rt: 1, otp: 1, trk: 1 });
  });

  test('report: an employee with no check-ins still appears', async () => {
    const report = await request(app).get('/api/attendance/report').set(owner).expect(200);
    const idle = report.body.filter(r => r.emp_id === id.idle);
    assert.equal(idle.length, 1);
    assert.equal(idle[0].total_working_days, 0);
  });
});

describe('§4.3 visits', () => {
  test('5 parallel posts of one offline visit -> one row', async () => {
    const body = { localId: 'pv-1', shop_id: id.shopA, lat: 15, lng: 73 };
    const res = await Promise.all(Array.from({ length: 5 }, () => request(app).post('/api/visits').set(so2).send(body)));
    assert.ok(res.every(r => r.status === 200 || r.status === 201));
    assert.equal(new Set(res.map(r => r.body.location_id)).size, 1);
    assert.equal((await q("SELECT COUNT(*) AS n FROM dbo.employee_location WHERE client_visit_id = 'pv-1'"))[0].n, 1);
  });

  test('a visit with no shop is accepted', async () => {
    await request(app).post('/api/visits').set(so2).send({ lat: 15, lng: 73 }).expect(201);
  });

  test('punch_out earlier than punch_in -> 400', { todo: 'BUG-15' }, async () => {
    const pin = new Date(Date.now() - 3600 * 1000).toISOString();
    const pout = new Date(Date.now() - 7200 * 1000).toISOString();
    await request(app).post('/api/visits').set(so2).send({ shop_id: id.shopA, lat: 15, lng: 73, punch_in: pin, punch_out: pout }).expect(400);
  });

  test('routes group visits by check-in, including one exactly at check-in and check-out', async () => {
    const emp = id.idle;
    await q(`INSERT INTO dbo.employee_checkin (in_out_id, emp_id, checkin_status, checkIn, checkOut, checkin_latitude, checkin_longitude)
             VALUES ((SELECT ISNULL(MAX(in_out_id), 0) + 1 FROM dbo.employee_checkin), @e, 0, '2026-11-10T09:00:00', '2026-11-10T18:00:00', 15, 73);
             INSERT INTO dbo.employee_location (latitude, longitude, punchIn, emp_id, shop_id) VALUES
               (15, 73, '2026-11-10T09:00:00', @e, @s), (15, 73, '2026-11-10T18:00:00', @e, @s), (15, 73, '2026-11-11T10:00:00', @e, @s);`,
    { e: emp, s: id.shopA });
    const routes = await request(app).get(`/api/employees/${emp}/visits`).set(owner).expect(200);
    assert.equal(routes.body.length, 1);
    assert.equal(routes.body[0].shops.length, 2);
  });
});

describe('§4.4 shops, regions, products', () => {
  const shop = (who, fields) => {
    let r = request(app).post('/api/shops').set(who);
    for (const [k, v] of Object.entries(fields)) r = r.field(k, String(v));
    return r;
  };

  test('shop validation', async () => {
    await shop(owner, { shop_name: 'x'.repeat(50), type: 1 }).expect(201);
    for (const f of [{ shop_name: 'x'.repeat(51), type: 1 }, { shop_name: '   ', type: 1 }, { shop_name: 'S', type: 1, mobile_no: '12345' },
      { shop_name: 'S', type: 1, email: 'x@' }, { shop_name: 'S', type: 0 }, { shop_name: 'S', type: 3 }, { shop_name: 'S', type: 'shop' },
      { shop_name: 'S', type: 1, latitude: 91, longitude: 73 }]) {
      assert.equal((await shop(owner, f)).status, 400, JSON.stringify(f));
    }
  });

  test('a latitude without a longitude -> 400', { todo: 'BUG-16' }, async () => {
    await shop(owner, { shop_name: 'Half', type: 1, latitude: 15 }).expect(400);
  });

  test('a replayed offline create with a photo keeps one file on disk', async () => {
    const before = countFiles('shop_images');
    const send = () => shop(so2, { shop_name: 'Photo Shop', type: 1, localId: 'photo-1' }).attach('image', PNG, { filename: 'p.png', contentType: 'image/png' });
    const first = await send().expect(201);
    const again = await send().expect(200);
    assert.equal(again.body.shop_id, first.body.shop_id);
    assert.equal(countFiles('shop_images'), before + 1);
  });

  test('deleting a shop with orders is a soft delete: the orders keep their shop', async () => {
    const s = await shop(owner, { shop_name: 'Has Orders', type: 1 }).expect(201);
    const o = await order(so, { shop_id: s.body.shop_id, items: [line()] }).expect(201);
    await request(app).delete(`/api/shops/${s.body.shop_id}`).set(owner).expect(200);
    const all = await request(app).get('/api/orders').set(owner).expect(200);
    assert.equal(all.body.find(x => x.order_id === o.body.order_id).shop_name, 'Has Orders');
  });

  test('regions: renaming to empty -> 400', async () => {
    await request(app).put(`/api/regions/${id.regionA}`).set(owner).send({ region_name: '  ' }).expect(400);
  });

  test('regions: a duplicate name in the same company -> 409', { todo: 'BUG-18' }, async () => {
    await request(app).post('/api/regions').set(owner).send({ region_name: 'North' }).expect(409);
  });

  test('regions: a region whose only shop was deleted can be deleted', { todo: 'BUG-19' }, async () => {
    const r = await request(app).post('/api/regions').set(owner).send({ region_name: 'Temp' }).expect(201);
    const s = await shop(owner, { shop_name: 'Gone', type: 1, region_id: r.body.region_id }).expect(201);
    await request(app).delete(`/api/shops/${s.body.shop_id}`).set(owner).expect(200);
    await request(app).delete(`/api/regions/${r.body.region_id}`).set(owner).expect(200);
  });

  test('product report totals match the delivered orders', async () => {
    const o = await order(so, { shop_id: id.shopA, items: [line({ price: 12.5, quantity: 4 })] }).expect(201);
    await request(app).post('/api/orders/deliver').set(owner).send([{ order_id: o.body.order_id, delivered_on: '2026-12-02' }]).expect(200);
    const report = await request(app).get('/api/products/report').set(owner).expect(200);
    const delivered = (await q("SELECT SUM(oi.total_price) AS s FROM order_book.orders o JOIN order_book.order_items oi ON oi.order_id = o.order_id WHERE o.company_id = 'C00001' AND o.is_delivered = 1"))[0].s;
    assert.equal(report.body.reduce((sum, r) => sum + Number(r.item_total_price), 0).toFixed(2), Number(delivered).toFixed(2));
  });
});

describe('§4.5 uploads and the file route', () => {
  const idProof = (buf, filename, contentType, field = 'image') =>
    request(app).post(`/api/employees/${id.empA}/id-proof`).set(owner).attach(field, buf, { filename, contentType });

  test('a PDF ID proof is stored as <uuid>.pdf; the client filename is ignored', async () => {
    const res = await idProof(PDF, '../../web.config.pdf', 'application/pdf').expect(201);
    assert.match(res.body.urls[0], /\/api\/files\/id_proofs\/C00001\/[0-9a-f-]{36}\.pdf$/);
    const file = await request(app).get(new URL(res.body.urls[0]).pathname).set(owner).expect(200);
    assert.match(file.headers['cache-control'], /^private/);
    await request(app).get(new URL(res.body.urls[0]).pathname).expect(401);
  });

  test('spoofed, wrong-type and empty files -> 400 and nothing left on disk', async () => {
    const before = countFiles('shop_images');
    const img = (buf, filename, contentType) => request(app).post(`/api/shops/${id.shopA}/image`).set(so)
      .attach('image', buf, { filename, contentType });
    await img(Buffer.from('MZ\x90\x00 this is an exe'), 'x.jpg', 'image/jpeg').expect(400);
    await img(Buffer.from('<html><script>alert(1)</script></html>'), 'x.jpg', 'image/jpeg').expect(400);
    await img(PDF, 'x.pdf', 'application/pdf').expect(400);
    await img(Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"/>'), 'x.svg', 'image/svg+xml').expect(400);
    await img(Buffer.alloc(0), 'x.png', 'image/png').expect(400);
    assert.equal(countFiles('shop_images'), before);
  });

  test('5 MB + 1 byte -> 413, two files or another field name -> 400, nothing left on disk', async () => {
    const before = countFiles('id_proofs');
    const big = Buffer.concat([PNG, Buffer.alloc(5 * 1024 * 1024 + 1 - PNG.length)]);
    await idProof(big, 'big.png', 'image/png').expect(413);
    await request(app).post(`/api/employees/${id.empA}/id-proof`).set(owner)
      .attach('image', PNG, { filename: 'a.png', contentType: 'image/png' })
      .attach('image', PNG, { filename: 'b.png', contentType: 'image/png' }).expect(400);
    await idProof(PNG, 'a.png', 'image/png', 'photo').expect(400);
    assert.equal(countFiles('id_proofs'), before);
  });

  test('more than 20 form fields -> 400', async () => {
    let r = request(app).post('/api/shops').set(owner);
    for (let i = 0; i < 21; i++) r = r.field(`f${i}`, 'x');
    await r.expect(400);
  });

  test('a failed DB write after a good upload leaves no orphan file', async () => {
    const before = countFiles('id_proofs');
    await request(app).post('/api/employees/999999/id-proof').set(owner)
      .attach('image', PNG, { filename: 'a.png', contentType: 'image/png' }).expect(404);
    assert.equal(countFiles('id_proofs'), before);
  });

  test('file route: traversal, odd names and folders never serve a file', async () => {
    const uuid = '0f8fad5b-d9cb-469f-a165-70867728950e';
    for (const p of [`shop_images/C00001/..%2f..%2f.env`, `shop_images/C00001/%2e%2e%2fweb.config`, `shop_images/C00001/....%2f%2fweb.config`,
      `shop_images/C00001/${uuid}.PNG`, `shop_images/C00001/${uuid}.png%00.jpg`, `shop_images/C00001/..%5c..%5capp.js`,
      `secret/C00001/${uuid}.png`, `shop_images/C00001/not-a-uuid.png`, `shop_images/C00001/${uuid}.pdf`,
      `shop_images/C%3A%5Cwindows/${uuid}.png`, `shop_images/C00001/${uuid}.png`]) {
      const res = await request(app).get(`/api/files/${p}`).set(owner);
      assert.ok([400, 404].includes(res.status), `${p} -> ${res.status}`);
    }
  });
});
