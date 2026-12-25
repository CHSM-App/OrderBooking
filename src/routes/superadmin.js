const express = require('express');
const config = require('../config');
const sa = require('../services/superadmin');
const limits = require('../middleware/limits');
const { requireSuperadmin } = require('../middleware/auth');
const v = require('../lib/validate');
const { HttpError } = require('../lib/errors');

const router = express.Router();
const COMPANY_ID = /^[A-Za-z0-9_-]{1,30}$/;

function companyParam(req) {
  v.assert(v.str(req.params.companyId, 'company_id', { required: true, pattern: COMPANY_ID }));
  return req.params.companyId;
}

router.post('/login', limits.superadminLogin, async (req, res) => {
  const token = await sa.login(req.body.username, req.body.password);
  if (!token) throw new HttpError(401, 'Invalid credentials');
  // httpOnly: page scripts (and any XSS) cannot read it. strict: never sent cross-site.
  res.cookie('sa_token', token, {
    httpOnly: true, secure: config.isProd, sameSite: 'strict', maxAge: sa.SESSION_MS, path: '/api/superadmin',
  });
  res.json({ success: true });
});

router.post('/logout', (req, res) => {
  res.clearCookie('sa_token', { path: '/api/superadmin' });
  res.json({ success: true });
});

router.use(requireSuperadmin);

router.get('/companies', async (req, res) => {
  res.json(await sa.companies());
});

router.get('/companies/:companyId/users', async (req, res) => {
  res.json(await sa.companyUsers(companyParam(req)));
});

router.post('/companies/:companyId/verify', async (req, res) => {
  await sa.verifyCompany(companyParam(req));
  res.json({ success: true, message: 'Company verified' });
});

router.post('/companies/:companyId/paid', async (req, res) => {
  const companyId = companyParam(req);
  v.assert(v.oneOf(req.body.is_paid, 'is_paid', [0, 1], { required: true }));
  const isPaid = Number(req.body.is_paid);
  await sa.setPaid(companyId, isPaid);
  res.json({ success: true, message: isPaid ? 'Company enabled' : 'Company disabled' });
});

// Body: { plan, max_field_staff?, trial_ends_at?, allow_van_sales, allow_ai_scan } (blank = no limit / no trial).
router.post('/companies/:companyId/plan', async (req, res) => {
  const companyId = companyParam(req);
  const b = req.body;
  v.assert(
    v.str(b.plan, 'plan', { required: true, max: 20 }),
    v.int(b.max_field_staff, 'max_field_staff', { min: 0, max: 100000 }),
    v.str(b.trial_ends_at, 'trial_ends_at', { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'trial_ends_at must be YYYY-MM-DD' }),
  );
  await sa.setPlan(companyId, {
    plan: b.plan.trim(), max_field_staff: v.isBlank(b.max_field_staff) ? null : Number(b.max_field_staff),
    trial_ends_at: v.blankToNull(b.trial_ends_at), allow_van_sales: b.allow_van_sales !== false && b.allow_van_sales !== 0,
    allow_ai_scan: b.allow_ai_scan === true || b.allow_ai_scan === 1,
  });
  res.json({ success: true, message: 'Plan saved' });
});

// Pending account deletion requests, due first.
router.get('/deletion-requests', async (req, res) => {
  res.json(await sa.deletionRequests());
});

router.post('/companies/:companyId/payments', async (req, res) => {
  const companyId = companyParam(req);
  const { payment_amount: amount, payment_date: date } = req.body;
  v.assert(
    v.money(amount, 'payment_amount', { required: true, min: 0.01 }),
    v.str(date, 'payment_date', { required: true, pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'payment_date must be YYYY-MM-DD' }),
  );
  await sa.recordPayment(companyId, Number(amount), date);
  res.status(201).json({ success: true, message: 'Payment recorded successfully' });
});

module.exports = router;
