// The account: deletion requests and terms acceptance (FEATURE_PLAN.md
// Phase 7; Billing Software's routes/account.js, mig 010 and 072).
// Deletion: the owner asks in the app (the signed-in OTP session is the
// proof); it is carried out after 30 days unless cancelled. The superadmin
// panel lists due requests and does the deletion.
const express = require('express');
const config = require('../config');
const { sql, getPool } = require('../db');
const { forbidden, conflict, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const v = require('../lib/validate');

const router = express.Router();
const DELAY_DAYS = 30;

const ownerOnly = (req, res, next) => (req.user.kind === 'admin' && req.user.is_owner
  ? next() : next(forbidden('Only the owner can delete the account.')));

router.get('/deletion', ownerOnly, async (req, res) => {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), req.user.company_id).query(`
    SELECT TOP 1 request_id, status, reason, scheduled_for, created_at FROM order_book.account_deletion_requests
    WHERE company_id = @cid ORDER BY request_id DESC`);
  res.json(r.recordset[0] ?? null);
});

// Body: { reason?, confirm: 'DELETE' }.
router.post('/deletion', ownerOnly, async (req, res) => {
  v.assert(
    v.str(req.body.reason, 'reason', { max: 500 }),
    req.body.confirm !== 'DELETE' && 'Type DELETE to confirm',
  );
  const pool = await getPool();
  try {
    const r = await pool.request().input('cid', sql.NVarChar(30), req.user.company_id).input('by', sql.Int, req.user.id)
      .input('phone', sql.NVarChar(20), req.user.mobile).input('reason', sql.NVarChar(500), v.blankToNull(req.body.reason))
      .input('days', sql.Int, DELAY_DAYS).query(`
        INSERT INTO order_book.account_deletion_requests (company_id, requested_by, phone, reason, scheduled_for)
        OUTPUT inserted.request_id, inserted.scheduled_for
        VALUES (@cid, @by, @phone, @reason, DATEADD(DAY, @days, SYSUTCDATETIME()))`);
    await audit(req.user, 'account.delete_request', { entityId: r.recordset[0].request_id });
    res.status(201).json({ success: true, scheduled_for: r.recordset[0].scheduled_for,
      message: `The account will be deleted on ${r.recordset[0].scheduled_for.toISOString().slice(0, 10)} unless you cancel.` });
  } catch (err) {
    if (err.number === 2627 || err.number === 2601) throw conflict('A deletion request is already pending.', 'DELETION_PENDING');
    throw err;
  }
});

router.post('/deletion/cancel', ownerOnly, async (req, res) => {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), req.user.company_id).query(`
    UPDATE order_book.account_deletion_requests SET status = 'cancelled'
    OUTPUT inserted.request_id WHERE company_id = @cid AND status = 'pending'`);
  if (!r.recordset[0]) throw notFound('No pending deletion request');
  await audit(req.user, 'account.delete_cancel', { entityId: r.recordset[0].request_id });
  res.json({ success: true, message: 'Deletion cancelled' });
});

// { version, accepted } for the signed-in user.
router.get('/terms', async (req, res) => {
  const pool = await getPool();
  const r = await pool.request().input('kind', sql.NVarChar(10), req.user.kind).input('id', sql.Int, req.user.id)
    .input('ver', sql.NVarChar(20), config.termsVersion).query(`
      SELECT 1 AS x FROM order_book.terms_acceptances WHERE user_kind = @kind AND user_id = @id AND terms_version = @ver`);
  res.json({ version: config.termsVersion, accepted: r.recordset.length > 0, url: `${config.publicBaseUrl}/login/privacy` });
});

router.post('/terms/accept', async (req, res) => {
  const pool = await getPool();
  await pool.request().input('cid', sql.NVarChar(30), req.user.company_id).input('kind', sql.NVarChar(10), req.user.kind)
    .input('id', sql.Int, req.user.id).input('ver', sql.NVarChar(20), config.termsVersion).input('ip', sql.NVarChar(45), req.ip || null)
    .query(`IF NOT EXISTS (SELECT 1 FROM order_book.terms_acceptances WHERE user_kind = @kind AND user_id = @id AND terms_version = @ver)
            INSERT INTO order_book.terms_acceptances (company_id, user_kind, user_id, terms_version, ip_address)
            VALUES (@cid, @kind, @id, @ver, @ip)`);
  await audit(req.user, 'terms.accept', { label: config.termsVersion });
  res.json({ success: true });
});

module.exports = router;
