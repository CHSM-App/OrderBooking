// Beats: route plans (FEATURE_PLAN.md Phase 9). Admins keep them; the SO or
// ASM reads today's. The report is GET /api/reports/beats (routes/reports.js).
const express = require('express');
const beats = require('../services/beats');
const { requireRole, requireField } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');

router.get('/', admin, async (req, res) => {
  res.json(await beats.list(req.user.company_id));
});

// The field user's beats for today, shops in visiting order with visited / ordered.
router.get('/today', requireField, async (req, res) => {
  res.json(await beats.today(req.user));
});

// Body: { beat_id?, name, employee_id?, weekdays (bit 0 Monday ... bit 6 Sunday), shop_ids (in order), is_active? }.
router.post('/', admin, async (req, res) => {
  const b = req.body;
  v.assert(
    v.id(b.beat_id, 'beat_id'),
    v.str(b.name, 'name', { required: true, max: 60 }),
    v.id(b.employee_id, 'employee_id'),
    v.int(b.weekdays, 'weekdays', { required: true, min: 0, max: 127 }),
    v.arr(b.shop_ids, 'shop_ids', { max: 300 }),
    ...(Array.isArray(b.shop_ids) ? b.shop_ids.map((s, i) => v.id(s, `shop_ids[${i}]`, { required: true })) : []),
    b.is_active !== undefined && typeof b.is_active !== 'boolean' && 'is_active must be true or false',
  );
  const id = await beats.save(req.user, {
    beat_id: v.isBlank(b.beat_id) ? null : Number(b.beat_id), name: b.name.trim(),
    employee_id: v.isBlank(b.employee_id) ? null : Number(b.employee_id), weekdays: Number(b.weekdays),
    shop_ids: b.shop_ids.map(Number), is_active: b.is_active,
  });
  res.status(b.beat_id ? 200 : 201).json({ success: true, beat_id: id, message: 'Beat saved' });
});

router.delete('/:id', admin, async (req, res) => {
  await beats.remove(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Beat deleted' });
});

module.exports = router;
