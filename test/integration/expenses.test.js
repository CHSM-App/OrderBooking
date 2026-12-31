// Expense claims, reports and GST access (FEATURE_PLAN.md Phase 6).
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
const today = () => nowIst().toISOString().slice(0, 10);
const q = (sql, inputs = {}) => getPool().then(p => {
  const r = p.request();
  for (const [k, v] of Object.entries(inputs)) r.input(k, v);
  return r.query(sql);
});

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const claim = fields => {
  const r = request(app).post('/api/expenses').set(bearer(emp.accessToken));
  for (const [k, v] of Object.entries(fields)) r.field(k, String(v));
  return r;
};

test('travel claims pay the day\'s distance at the company rate; the admin decides', async () => {
  await claim({ claim_date: today(), type: 'travel' }).expect(400, /rate per km/);
  await q("UPDATE order_book.company SET ta_rate_per_km = 5 WHERE company_id = 'C00001'");
  await claim({ claim_date: today(), type: 'travel' }).expect(400, /No distance/);
  await q(`INSERT INTO dbo.employee_checkin (in_out_id, emp_id, checkin_status, checkIn, checkOut, total_distance_km)
           VALUES ((SELECT ISNULL(MAX(in_out_id), 0) + 1 FROM dbo.employee_checkin), @e, 0,
                   DATEADD(HOUR, 9, CAST(@d AS DATETIME)), DATEADD(HOUR, 18, CAST(@d AS DATETIME)), 12.4)`,
  { e: id.empA, d: today() });

  const preview = (await request(app).get(`/api/expenses/travel?date=${today()}`).set(bearer(emp.accessToken)).expect(200)).body;
  assert.deepEqual(preview, { distance_km: 12.4, rate_per_km: 5, amount: 62 });
  const travel = await claim({ claim_date: today(), type: 'travel', amount: 9999 }).expect(201);
  await claim({ claim_date: today(), type: 'travel' }).expect(409, /already exists/);
  const food = await claim({ claim_date: today(), type: 'food', amount: 150, description: 'Lunch' }).expect(201);
  await claim({ claim_date: today(), type: 'food' }).expect(400, /amount/);

  const mine = (await request(app).get('/api/expenses').set(bearer(emp.accessToken)).expect(200)).body;
  assert.deepEqual(mine.map(c => [c.type, Number(c.amount)]).sort(), [['food', 150], ['travel', 62]], 'the typed amount is ignored for travel');

  await request(app).post(`/api/expenses/${travel.body.claim_id}/decide`).set(bearer(emp.accessToken)).send({ status: 'approved' }).expect(403);
  await request(app).post(`/api/expenses/${travel.body.claim_id}/decide`).set(bearer(admin.accessToken)).send({ status: 'approved' }).expect(200);
  await request(app).post(`/api/expenses/${travel.body.claim_id}/decide`).set(bearer(admin.accessToken)).send({ status: 'rejected' }).expect(404);
  await request(app).post(`/api/expenses/${food.body.claim_id}/decide`).set(bearer(admin.accessToken))
    .send({ status: 'rejected', note: 'No bill' }).expect(200);
  const pending = (await request(app).get('/api/expenses?status=pending').set(bearer(admin.accessToken))).body;
  assert.equal(pending.length, 0);
  const audit = (await request(app).get('/api/audit?entity=expense').set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(audit.map(a => a.event_type).sort(), ['expense.approve', 'expense.create', 'expense.create', 'expense.reject']);
});

test('daily expenses: own in the field, the company\'s in the office, the owner\'s marked', async () => {
  const add = (token, scope, body) => request(app).post(`/api/daily-expenses/${scope}`).set(bearer(token)).send(body);
  const get = async (token, scope) => (await request(app).get(`/api/daily-expenses/${scope}`).set(bearer(token)).expect(200)).body;

  await add(emp.accessToken, 'mine', { title: ' Petrol ', amount: 200, client_id: 'dx-1' }).expect(201);
  await add(emp.accessToken, 'mine', { title: 'Petrol', amount: 200, client_id: 'dx-1' }).expect(200); // a retry
  await add(emp.accessToken, 'mine', { title: 'Tea', amount: 20 }).expect(201);
  await add(emp.accessToken, 'mine', { title: 'petrol', amount: 150 }).expect(201);
  await add(emp.accessToken, 'mine', { title: 'Tea', amount: 0 }).expect(400, /amount/);
  await add(emp.accessToken, 'mine', { title: ' ', amount: 5 }).expect(400, /title/);
  await add(emp.accessToken, 'office', { title: 'Rent', amount: 5 }).expect(403);
  await request(app).get('/api/daily-expenses/office').set(bearer(emp.accessToken)).expect(403);
  await add(admin.accessToken, 'office', { title: 'Rent', amount: 5000 }).expect(201);
  await add(admin.accessToken, 'mine', { title: 'Toll', amount: 60 }).expect(201); // the owner in field mode

  const mine = await get(emp.accessToken, 'mine');
  assert.deepEqual(mine.expenses.map(x => [x.title, x.amount, x.expense_date]), [['petrol', 150, today()], ['Tea', 20, today()], ['Petrol', 200, today()]]);
  assert.equal(mine.titles.length, 2);
  assert.equal(mine.titles[0].toLowerCase(), 'petrol', 'most used first, any case');
  assert.deepEqual((await get(admin.accessToken, 'mine')).expenses.map(x => x.title), ['Toll'], 'field mode sees its own');

  const office = await get(admin.accessToken, 'office');
  assert.deepEqual(office.expenses.map(x => [x.title, x.name, x.by_owner]), [
    ['Toll', 'Asha Admin', true], ['Rent', 'Asha Admin', true],
    ['petrol', 'Esha A', false], ['Tea', 'Esha A', false], ['Petrol', 'Esha A', false],
  ]);
  assert.equal(office.titles.length, 4);
});

test('reports and GST are the admin\'s; GST needs GST on', async () => {
  for (const path of ['/api/reports/dashboard', '/api/reports/sales?by=day', '/api/reports/profit', '/api/audit']) {
    await request(app).get(path).set(bearer(emp.accessToken)).expect(403);
    await request(app).get(path).set(bearer(admin.accessToken)).expect(200);
  }
  await request(app).get('/api/reports/sales?by=nope').set(bearer(admin.accessToken)).expect(400);
  const off = await request(app).get('/api/gst/pack?month=2026-12').set(bearer(admin.accessToken)).expect(409);
  assert.equal(off.body.code, 'GST_OFF');
  // Employees still reach their own routes (the /api mount guards per route).
  await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).expect(200);
});
