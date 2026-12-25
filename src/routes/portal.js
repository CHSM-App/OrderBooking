// The shop's ordering link, JSON side (FEATURE_PLAN.md Phase 8). Mounted on
// /api/portal before requireAuth: these routes take a portal session token
// (services/portal.js), never an app token. The page is GET /s/:token.
const express = require('express');
const portal = require('../services/portal');
const limits = require('../middleware/limits');
const v = require('../lib/validate');

const router = express.Router();

// Body: { token } (the link's key). The code goes to the shop's own mobile.
router.post('/otp/send', limits.otpSendIp, limits.portalOtp, async (req, res) => {
  res.json(await portal.sendOtp(req.body.token));
});

// Body: { token, otp } -> { access_token, expires_in }.
router.post('/otp/verify', limits.otpVerify, async (req, res) => {
  res.json(await portal.verifyOtp(req.body.token, req.body.otp));
});

// Everything below: Authorization: Bearer <access_token from /otp/verify>.
router.use(limits.portal, async (req, res, next) => {
  const m = /^Bearer\s+(\S+)$/i.exec(req.get('authorization') || '');
  req.shop = await portal.session(m ? m[1] : '');
  next();
});

router.get('/me', (req, res) => res.json(portal.me(req.shop)));

router.get('/catalogue', async (req, res) => {
  res.json(await portal.catalogue(req.shop));
});

router.get('/orders', async (req, res) => {
  res.json(await portal.myOrders(req.shop));
});

// Body: { items: [{ sub_item_id, quantity (boxes), loose_qty (pieces) }], notes }.
// Prices come from the server (the shop's price list).
router.post('/orders', async (req, res) => {
  const { items, notes } = req.body;
  v.assert(
    v.arr(items, 'items', { min: 1, max: 100 }),
    v.str(notes, 'notes', { max: 500 }),
    ...(Array.isArray(items) ? items.flatMap((it, i) => [
      v.id(it && it.sub_item_id, `items[${i}].sub_item_id`, { required: true }),
      v.int(it && it.quantity, `items[${i}].quantity`, { required: true, min: 0, max: 100000 }),
      v.int(it && it.loose_qty, `items[${i}].loose_qty`, { min: 0, max: 100000 }),
      it && Number(it.quantity) === 0 && !Number(it.loose_qty) && `items[${i}]: quantity is required`,
    ]) : []),
  );
  res.status(201).json(await portal.placeOrder(req.shop, {
    notes: v.blankToNull(notes),
    items: items.map(it => ({ sub_item_id: Number(it.sub_item_id), quantity: Number(it.quantity), loose_qty: Number(it.loose_qty) || 0 })),
  }));
});

router.post('/orders/:id/cancel', async (req, res) => {
  await portal.cancelMine(req.shop, v.idParam(req.params.id));
  res.json({ success: true, message: 'Order cancelled' });
});

router.get('/account', async (req, res) => {
  res.json(await portal.account(req.shop));
});

module.exports = router;
