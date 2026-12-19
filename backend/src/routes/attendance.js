const express = require('express');
const attendance = require('../services/attendance');
const limits = require('../middleware/limits');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

function coords(b) {
  v.assert(v.lat(b.latitude, 'latitude', { required: true }), v.lng(b.longitude, 'longitude', { required: true }));
  return [Number(b.latitude), Number(b.longitude)];
}

// The employee is always the caller (was /:emp_id in the URL).
router.post('/check-in', requireRole('employee'), async (req, res) => {
  res.json(await attendance.checkIn(req.user.id, ...coords(req.body)));
});

router.post('/check-out', requireRole('employee'), limits.checkout, async (req, res) => {
  res.json(await attendance.checkOut(req.user.id, ...coords(req.body)));
});

router.get('/today', requireRole('employee'), async (req, res) => {
  res.json(await attendance.today(req.user.id));
});

router.get('/report', requireRole('admin'), async (req, res) => {
  res.json(await attendance.report(req.user.company_id));
});

module.exports = router;
