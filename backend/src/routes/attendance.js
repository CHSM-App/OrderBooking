const express = require('express');
const attendance = require('../services/attendance');
const tracking = require('../services/tracking');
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

// Background location while punched in: [{ latitude, longitude, accuracy,
// recorded_at }], up to 100 per call (an offline buffer is sent in one go).
router.post('/track', requireRole('employee'), limits.track, async (req, res) => {
  const points = req.body.points;
  v.assert(v.arr(points, 'points', { min: 1, max: 100 }));
  const clean = points.map((p, i) => {
    v.assert(
      v.lat(p && p.latitude, `points[${i}].latitude`, { required: true }),
      v.lng(p && p.longitude, `points[${i}].longitude`, { required: true }),
      v.num(p && p.accuracy, `points[${i}].accuracy`, { min: 0, max: 999999.99 }),
      v.str(p && p.recorded_at, `points[${i}].recorded_at`, { max: 40 }),
    );
    return {
      latitude: Number(p.latitude),
      longitude: Number(p.longitude),
      accuracy: v.isBlank(p.accuracy) ? null : Math.round(Number(p.accuracy) * 100) / 100,
      recorded_at: v.blankToNull(p.recorded_at),
    };
  });
  res.json(await tracking.record(req.user, clean));
});

// Admin live map: everyone punched in, at their latest known position.
router.get('/live', requireRole('admin'), async (req, res) => {
  res.json(await tracking.live(req.user.company_id));
});

router.get('/report', requireRole('admin'), async (req, res) => {
  res.json(await attendance.report(req.user.company_id));
});

module.exports = router;
