// Attendance for staff without the app (migration 036): the admin's register.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { nowIst } = require('../../src/lib/dates');

let admin;
let emp;
const today = () => nowIst().toISOString().slice(0, 10);

before(async () => {
  await reset();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

test('staff register: add, mark, re-mark, clear, monthly count, and the guards', async () => {
  const add = name => request(app).post('/api/staff').set(bearer(admin.accessToken))
    .send({ staff_name: name, designation: 'Driver' }).expect(201).then(r => r.body.staff_id);
  const ravi = await add('Ravi');
  const sunil = await add('Sunil');
  const put = (marks, date = today()) => request(app).put('/api/staff/attendance').set(bearer(admin.accessToken)).send({ date, marks });

  let day = (await request(app).get('/api/staff/attendance').set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(day.rows.map(r => [r.staff_name, r.status]), [['Ravi', null], ['Sunil', null]]);

  await put([{ staff_id: ravi, status: 'present' }, { staff_id: sunil, status: 'half' }]).expect(200);
  await put([{ staff_id: ravi, status: 'absent' }]).expect(200); // re-marking replaces, Sunil untouched
  day = (await request(app).get(`/api/staff/attendance?date=${today()}`).set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(day.rows.map(r => r.status), ['absent', 'half']);

  const rep = (await request(app).get(`/api/staff/attendance/report?month=${today().slice(0, 7)}`).set(bearer(admin.accessToken)).expect(200)).body;
  const s = rep.rows.find(r => r.staff_id === sunil);
  assert.equal(s.half, 1);
  assert.equal(s.days_worked, 0.5);

  await put([{ staff_id: ravi, status: null }]).expect(200);
  const left = await getPool().then(p => p.request().query(`SELECT COUNT(*) AS n FROM order_book.staff_attendance WHERE staff_id = ${ravi}`));
  assert.equal(left.recordset[0].n, 0);

  // Inactive: off the register unless marked that day, still in the report.
  await request(app).put(`/api/staff/${ravi}`).set(bearer(admin.accessToken))
    .send({ staff_name: 'Ravi', designation: null, mobile: null, active: false }).expect(200);
  day = (await request(app).get('/api/staff/attendance').set(bearer(admin.accessToken)).expect(200)).body;
  assert.deepEqual(day.rows.map(r => r.staff_name), ['Sunil']);

  await put([{ staff_id: sunil, status: 'late' }]).expect(400);
  await put([{ staff_id: sunil, status: 'present' }], '2999-01-01').expect(400);
  await put([{ staff_id: 2147483000, status: 'present' }]).expect(404);
  await request(app).get('/api/staff/attendance').set(bearer(emp.accessToken)).expect(403);
});
