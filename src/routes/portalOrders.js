// The admin's side of the shop ordering links (FEATURE_PLAN.md Phase 8):
// each shop's link, and the queue of orders shops placed from it. Mounted on
// /api (after requireAuth), admin only on every route.
const express = require('express');
const portal = require('../services/portal');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');

router.get('/shops/:id/portal-link', admin, async (req, res) => {
  res.json(await portal.link(req.user, v.idParam(req.params.id)));
});

// A new link: the old one (and anyone signed in with it) stops working.
router.post('/shops/:id/portal-link', admin, async (req, res) => {
  res.json(await portal.setLink(req.user, v.idParam(req.params.id), true));
});

router.delete('/shops/:id/portal-link', admin, async (req, res) => {
  res.json(await portal.setLink(req.user, v.idParam(req.params.id), false));
});

// Query: status = pending (default) | accepted | rejected | cancelled | all.
router.get('/portal-orders', admin, async (req, res) => {
  const { status } = req.query;
  v.assert(v.oneOf(status, 'status', ['pending', 'accepted', 'rejected', 'cancelled', 'all']));
  res.json(await portal.list(req.user, { status }));
});

// Body: { employee_id? }: who the order goes to (default: the region's only SO/ASM).
router.post('/portal-orders/:id/accept', admin, async (req, res) => {
  v.assert(v.id(req.body.employee_id, 'employee_id'));
  const r = await portal.accept(req.user, v.idParam(req.params.id), {
    employee_id: v.isBlank(req.body.employee_id) ? null : Number(req.body.employee_id),
  });
  res.json({ success: true, message: 'Order accepted', ...r });
});

// Body: { reason? } (the shop sees it).
router.post('/portal-orders/:id/reject', admin, async (req, res) => {
  v.assert(v.str(req.body.reason, 'reason', { max: 200 }));
  await portal.reject(req.user, v.idParam(req.params.id), v.blankToNull(req.body.reason));
  res.json({ success: true, message: 'Order rejected' });
});

module.exports = router;
