// Platform superadmin (the RetailPulse operator, NOT a company owner).
// Replaces sp_super_admin. Credentials come from env (bcrypt hash).
const crypto = require('crypto');
const bcrypt = require('bcrypt');
const config = require('../config');
const { sql, getPool, withTransaction } = require('../db');
const { notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const tokens = require('../lib/tokens');
const { forgetAll } = require('../middleware/auth');

const SESSION_MS = 30 * 60 * 1000;
const ACTOR = { kind: 'superadmin' };
// Compared against when no hash is configured, so the code path (and timing) is the same.
const DUMMY_HASH = bcrypt.hashSync(crypto.randomBytes(16).toString('hex'), 10);

// Always runs bcrypt (even for a wrong username) so timing does not reveal
// which field was wrong; the username compare is constant-time.
async function login(username, password) {
  const expected = Buffer.from(String(config.superadmin.id || ''));
  const given = Buffer.from(String(username || ''));
  const userOk = expected.length > 0 && given.length === expected.length && crypto.timingSafeEqual(given, expected);
  const passOk = await bcrypt.compare(String(password || ''), config.superadmin.passwordHash || DUMMY_HASH);
  if (!userOk || !passOk) return null;
  return tokens.signTyped('superadmin', { sub: 'superadmin' }, SESSION_MS / 1000);
}

// Same columns login_user_vw exposes, minus the unused token column.
const USER_COLUMNS = `name, role, company_id, gstin_no, company_name, is_verified, is_paid, payment_date, mobile_no,
  user_id, role_id, emp_email, region_id, active_status, joining_date, address, checkin_status, is_superadmin`;

async function companies() {
  const pool = await getPool();
  const r = await pool.request().query(
    `SELECT ${USER_COLUMNS} FROM dbo.login_user_vw WHERE role_id = 1 AND is_superadmin = 1 ORDER BY company_id`);
  return r.recordset;
}

async function companyUsers(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .query(`SELECT ${USER_COLUMNS} FROM dbo.login_user_vw WHERE company_id = @cid ORDER BY role_id, name`);
  return r.recordset;
}

async function updateCompany(companyId, setSql, input = r => r) {
  const pool = await getPool();
  const r = await input(pool.request().input('cid', sql.NVarChar(30), companyId))
    .query(`UPDATE order_book.company SET ${setSql} WHERE company_id = @cid`);
  if (r.rowsAffected[0] !== 1) throw notFound('Company not found');
  forgetAll(); // company state is part of every user's cached account state
}

// is_verified: 0 = verified (legacy inverted flag; see migration 009).
async function verifyCompany(companyId) {
  await updateCompany(companyId, 'is_verified = 0');
  await audit(ACTOR, 'company.verify', { companyId, entityId: companyId });
}

async function setPaid(companyId, isPaid) {
  await updateCompany(companyId, 'is_paid = @paid', r => r.input('paid', sql.Int, isPaid));
  await audit(ACTOR, 'company.set_paid', { companyId, entityId: companyId, newValues: { is_paid: isPaid } });
}

// The plan and its gates (migration 028). p: { plan, max_field_staff, trial_ends_at, allow_van_sales, allow_ai_scan }.
async function setPlan(companyId, p) {
  await updateCompany(companyId,
    '[plan] = @plan, max_field_staff = @max, trial_ends_at = @trial, allow_van_sales = @van, allow_ai_scan = @ai',
    r => r.input('plan', sql.NVarChar(20), p.plan).input('max', sql.Int, p.max_field_staff)
      .input('trial', sql.Date, p.trial_ends_at).input('van', sql.Bit, p.allow_van_sales).input('ai', sql.Bit, p.allow_ai_scan));
  await audit(ACTOR, 'company.plan', { companyId, entityId: companyId, newValues: p });
}

// Pending deletion requests, the due ones first (carried out by hand).
async function deletionRequests() {
  const pool = await getPool();
  const r = await pool.request().query(`
    SELECT d.request_id, d.company_id, c.company_name, d.phone, d.reason, d.scheduled_for, d.created_at,
           CASE WHEN d.scheduled_for <= SYSUTCDATETIME() THEN 1 ELSE 0 END AS due
    FROM order_book.account_deletion_requests d JOIN order_book.company c ON c.company_id = d.company_id
    WHERE d.status = 'pending' ORDER BY d.scheduled_for`);
  return r.recordset;
}

async function recordPayment(companyId, amount, paymentDate) {
  await withTransaction(async tx => {
    const r = await tx.request().input('cid', sql.NVarChar(30), companyId)
      .query('UPDATE order_book.company SET is_paid = 1 WHERE company_id = @cid');
    if (r.rowsAffected[0] !== 1) throw notFound('Company not found');
    await tx.request()
      .input('cid', sql.NVarChar(30), companyId)
      .input('amt', sql.Decimal(10, 2), amount)
      .input('dt', sql.Date, paymentDate)
      .query('INSERT INTO order_book.payments (company_id, payment_amount, payment_date) VALUES (@cid, @amt, @dt)');
  });
  forgetAll();
  await audit(ACTOR, 'payment.record', { companyId, entityId: companyId, newValues: { amount, payment_date: paymentDate } });
}

module.exports = { SESSION_MS, login, companies, companyUsers, verifyCompany, setPaid, setPlan, deletionRequests, recordPayment };
