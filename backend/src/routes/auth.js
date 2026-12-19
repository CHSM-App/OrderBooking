const express = require('express');
const auth = require('../services/auth');
const limits = require('../middleware/limits');
const { requireAuth } = require('../middleware/auth');
const { notFound } = require('../lib/errors');

const router = express.Router();

router.post('/otp/send', limits.otpSendIp, limits.otpSendPhone, async (req, res) => {
  res.json(await auth.sendOtp(req.body.mobile_no));
});

// Registered number -> session tokens + profile.
// Unregistered number -> { registered: false, signupToken } for /register.
router.post('/otp/verify', limits.otpVerify, async (req, res) => {
  res.json(await auth.verifyOtp(req.body.mobile_no, req.body.otp, req.body.deviceDetails));
});

router.post('/register', limits.register, async (req, res) => {
  const m = /^Bearer\s+(\S+)$/i.exec(req.get('authorization') || '');
  res.status(201).json(await auth.register(m && m[1], req.body));
});

router.post('/refresh', limits.refresh, async (req, res) => {
  res.json(await auth.refresh(req.body.refreshToken));
});

router.post('/logout', async (req, res) => {
  res.json(await auth.logout(req.body.refreshToken));
});

// Current user's profile (replaces checkPhone / adminDetails / fetchEmployeeInfo by mobile).
router.get('/me', requireAuth, async (req, res) => {
  const user = await auth.profile(req.user.kind, req.user.id);
  if (!user) throw notFound();
  res.json(user);
});

module.exports = router;
