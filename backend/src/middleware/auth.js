// Authentication and authorization for /api.
const { sql, getPool, withTransaction } = require('../db');
const { nowIst } = require('../lib/dates');
const { als, errorOnce } = require('../logger');
const { HttpError, forbidden } = require('../lib/errors');
const { verifyAccess, verifyTyped } = require('../lib/tokens');

const CACHE_MS = 60 * 1000;
const cache = new Map(); // ponytail: per-process cache; one iisnode process (web.config). Move to Redis if scaled out.

const ACCOUNT_SQL = {
  admin: `SELECT a.admin_id AS id, a.role_id, a.company_id, a.mobile_no, a.active_status, a.sessions_valid_after,
                 a.is_superadmin, CAST(NULL AS INT) AS region_id, c.is_verified, c.is_paid, c.trial_ends_at, a.field_emp_id
          FROM dbo.admin_login a JOIN order_book.company c ON c.company_id = a.company_id
          WHERE a.admin_id = @id`,
  employee: `SELECT e.emp_id AS id, e.role_id, e.company_id, e.emp_mobile AS mobile_no, e.active_status, e.sessions_valid_after,
                    CAST(0 AS BIT) AS is_superadmin, e.region_id, c.is_verified, c.is_paid, c.trial_ends_at, CAST(NULL AS INT) AS field_emp_id
             FROM dbo.employee_login e JOIN order_book.company c ON c.company_id = e.company_id
             WHERE e.emp_id = @id`,
};

// Live account state, so disabling a user, changing a role or a PIN/OTP
// session reset takes effect within CACHE_MS instead of at token expiry.
// Fail-open to the last known state on a DB error: failing closed would sign
// out every device during a short DB blip. With no known state, fail closed.
async function accountState(kind, id) {
  const key = `${kind}:${id}`;
  const hit = cache.get(key);
  if (hit && Date.now() - hit.at < CACHE_MS) return hit.value;
  try {
    const pool = await getPool();
    const r = await pool.request().input('id', sql.Int, id).query(ACCOUNT_SQL[kind]);
    const value = r.recordset[0] || null;
    cache.set(key, { value, at: Date.now() });
    return value;
  } catch (err) {
    if (hit) {
      errorOnce('account-state', { err }, 'account lookup failed; using last known state');
      return hit.value;
    }
    throw new HttpError(503, 'Service temporarily unavailable. Please retry.');
  }
}

const forgetAccount = (kind, id) => cache.delete(`${kind}:${id}`);
// A company-wide change (superadmin disables/enables it) affects all its users.
const forgetAll = () => cache.clear();

const WRITE_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

async function requireAuth(req, res, next) {
  const m = /^Bearer\s+(\S+)$/i.exec(req.get('authorization') || '');
  if (!m) throw new HttpError(401, 'Please sign in', 'AUTH_REQUIRED');
  let p;
  try {
    p = verifyAccess(m[1]);
  } catch {
    throw new HttpError(401, 'Session expired. Please sign in again.', 'TOKEN_INVALID');
  }
  const acct = await accountState(p.kind, p.uid);
  // active_status 0 = active. Company is_verified is informational only (superadmin panel).
  if (!acct || acct.active_status !== 0) {
    throw new HttpError(401, 'This account is disabled.', 'ACCOUNT_DISABLED');
  }
  if (acct.sessions_valid_after && p.iat * 1000 < acct.sessions_valid_after.getTime()) {
    throw new HttpError(401, 'Session expired. Please sign in again.', 'TOKEN_INVALID');
  }
  req.user = {
    kind: p.kind,
    id: acct.id,
    role_id: acct.role_id,
    company_id: acct.company_id, // tenant: ALWAYS from here, never from the request
    mobile: acct.mobile_no,
    region_id: acct.region_id,
    is_owner: Boolean(acct.is_superadmin),
    field_emp_id: acct.field_emp_id,
  };
  const store = als.getStore();
  if (store) Object.assign(store, { user_id: req.user.id, company_id: req.user.company_id });
  seen(req);
  // Business gate: a company the superadmin disabled (is_paid = 0), or one
  // past its trial and not paid, can still read and export, but not write.
  // NULL (never set) is allowed. Money already taken offline still syncs, and
  // the account itself (terms, deletion, inbox) stays manageable.
  const today = nowIst().toISOString().slice(0, 10);
  const trialOver = acct.is_paid !== 1 && acct.trial_ends_at && acct.trial_ends_at.toISOString().slice(0, 10) < today;
  if ((acct.is_paid === 0 || trialOver) && WRITE_METHODS.has(req.method) && !ALWAYS_WRITABLE.test(req.originalUrl)) {
    throw new HttpError(403, trialOver ? 'Your trial has ended. Please contact support to continue.'
      : 'Your subscription is inactive. Please contact support.', 'SUBSCRIPTION_INACTIVE');
  }
  next();
}

const ALWAYS_WRITABLE = /^\/api\/(invoices\/van|receipts|account|notifications\/read)\b/;

// Last seen and app version (migration 027), written at most every 5 minutes
// per user, after the response path (never slows or fails a request).
const SEEN_MS = 5 * 60 * 1000;
const lastSeen = new Map(); // ponytail: per process, like the account cache
function seen(req) {
  const key = `${req.user.kind}:${req.user.id}`;
  const version = (req.get('x-app-version') || '').slice(0, 30) || null;
  const prev = lastSeen.get(key);
  if (prev && Date.now() - prev.at < SEEN_MS && prev.version === version) return;
  lastSeen.set(key, { at: Date.now(), version });
  const table = req.user.kind === 'admin' ? 'dbo.admin_login SET' : 'dbo.employee_login SET';
  const idCol = req.user.kind === 'admin' ? 'admin_id' : 'emp_id';
  getPool().then(pool => pool.request().input('id', sql.Int, req.user.id).input('v', sql.NVarChar(30), version)
    .query(`UPDATE ${table} last_active_at = SYSUTCDATETIME(), app_version = COALESCE(@v, app_version) WHERE ${idCol} = @id`))
    .catch(err => errorOnce('last-seen', { err }, 'last-seen update failed'));
}

// requireRole('admin') | requireRole('employee') | requireRole('admin', 'employee')
// 'employee' covers field roles 2 (sales) and 3 (distributor/godown staff).
const requireRole = (...kinds) => (req, res, next) => (kinds.includes(req.user.kind) ? next() : next(forbidden()));

// The admin's linked field employee row (migration 014), created on first use.
async function fieldAccount(user) {
  const empId = await withTransaction(async tx => {
    const a = await tx.request().input('id', sql.Int, user.id)
      .query('SELECT admin_name, field_emp_id FROM dbo.admin_login WITH (UPDLOCK, HOLDLOCK) WHERE admin_id = @id');
    if (a.recordset[0].field_emp_id) return a.recordset[0].field_emp_id; // a concurrent request made it
    // role_id 1: no outlet-type restriction (scope.js). No mobile: never signs in by OTP.
    const e = await tx.request().input('name', sql.NVarChar(50), a.recordset[0].admin_name || 'Admin')
      .input('cid', sql.NVarChar(30), user.company_id).input('joined', sql.Date, nowIst())
      .query(`INSERT INTO dbo.employee_login (emp_name, role_id, active_status, joining_date, company_id)
              OUTPUT inserted.emp_id VALUES (@name, 1, 0, @joined, @cid)`);
    const id = e.recordset[0].emp_id;
    await tx.request().input('id', sql.Int, user.id).input('emp', sql.Int, id)
      .query('UPDATE dbo.admin_login SET field_emp_id = @emp WHERE admin_id = @id');
    return id;
  });
  forgetAccount('admin', user.id);
  return empId;
}

// SO/ASM work (attendance, visits, own orders). Employees pass as they are; an
// admin acts as their field account, so the work is recorded under their own
// name. Being the admin's token, disabling the admin also ends this access.
async function requireField(req, res, next) {
  if (req.user.kind === 'admin') {
    const empId = req.user.field_emp_id || await fieldAccount(req.user);
    req.user = { ...req.user, kind: 'employee', id: empId, role_id: 1, region_id: null, admin_id: req.user.id };
  } else if (req.user.kind !== 'employee') {
    throw forbidden();
  }
  next();
}

// Employees may only touch their own data; admins any employee of their company
// (the service still filters by company_id).
function selfOrAdmin(req, empId) {
  if (req.user.kind === 'employee' && req.user.id !== empId) throw forbidden();
}

// Superadmin web panel: httpOnly cookie only, typed token only.
function requireSuperadmin(req, res, next) {
  const token = req.cookies && req.cookies.sa_token;
  if (!token) throw new HttpError(401, 'Please sign in', 'AUTH_REQUIRED');
  try {
    req.superadmin = verifyTyped('superadmin', token);
  } catch {
    throw new HttpError(401, 'Session expired. Please sign in again.', 'TOKEN_INVALID');
  }
  next();
}

module.exports = { requireAuth, requireRole, requireField, requireSuperadmin, selfOrAdmin, forgetAccount, forgetAll, accountState };
