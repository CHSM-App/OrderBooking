// Staff without the app and their attendance register (admin only, see app.js).
const express = require('express');
const staff = require('../services/staff');
const { nowIst } = require('../lib/dates');
const { badRequest } = require('../lib/errors');
const v = require('../lib/validate');

const router = express.Router();
const DATE = { pattern: /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/, patternMsg: 'date must be YYYY-MM-DD' };
const MONTH = { pattern: /^\d{4}-(0[1-9]|1[0-2])$/, patternMsg: 'month must be YYYY-MM' };
const STATUSES = ['present', 'half', 'absent', 'leave'];
const todayIst = () => nowIst().toISOString().slice(0, 10);

// Default today; never a future day (a register records what happened).
function dateOf(d) {
  v.assert(v.str(d, 'date', DATE));
  const date = v.blankToNull(d) ?? todayIst();
  if (date > todayIst()) throw badRequest('date cannot be in the future');
  return date;
}

function staffBody(b) {
  v.assert(
    v.str(b.staff_name, 'staff_name', { required: true, max: 50 }),
    v.str(b.designation, 'designation', { max: 50 }),
    v.mobile(b.mobile, 'mobile'),
  );
  return { staff_name: v.titleCase(b.staff_name), designation: v.blankToNull(b.designation), mobile: v.blankToNull(b.mobile) };
}

// Query: date (default today) -> { date, rows: [{ staff_id, staff_name, designation, mobile, active, status }] }.
router.get('/attendance', async (req, res) => {
  res.json(await staff.day(req.user.company_id, dateOf(req.query.date)));
});

// Body: { date, marks: [{ staff_id, status: present | half | absent | leave | null }] }.
router.put('/attendance', async (req, res) => {
  const marks = req.body.marks;
  v.assert(v.arr(marks, 'marks', { min: 1, max: 500 }));
  v.assert(...marks.flatMap((m, i) => [
    v.id(m && m.staff_id, `marks[${i}].staff_id`, { required: true }),
    v.oneOf(m && m.status, `marks[${i}].status`, STATUSES),
  ]));
  const date = dateOf(req.body.date);
  await staff.mark(req.user, date, marks.map(m => ({ staff_id: Number(m.staff_id), status: v.blankToNull(m.status) })));
  res.json({ success: true, message: 'Attendance saved' });
});

// Query: month (default this month).
router.get('/attendance/report', async (req, res) => {
  v.assert(v.str(req.query.month, 'month', MONTH));
  res.json(await staff.report(req.user.company_id, v.blankToNull(req.query.month) ?? todayIst().slice(0, 7)));
});

router.post('/', async (req, res) => {
  const id = await staff.create(req.user.company_id, staffBody(req.body));
  res.status(201).json({ success: true, staff_id: id, message: 'Staff added' });
});

// Body: { staff_name, designation, mobile, active } (all fields, as the edit form sends them).
router.put('/:id', async (req, res) => {
  const id = v.idParam(req.params.id, 'staff_id');
  v.assert(v.oneOf(req.body.active, 'active', [true, false], { required: true }));
  await staff.update(req.user.company_id, id, { ...staffBody(req.body), active: req.body.active });
  res.json({ success: true, message: 'Staff updated' });
});

module.exports = router;
