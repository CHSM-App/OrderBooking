// Authentication and authorization for /api.
const { sql, getPool } = require('../db');
const { als, errorOnce } = require('../logger');
const { HttpError, forbidden } = require('../lib/errors');
const { verifyAccess, verifyTyped } = require('../lib/tokens');

const CACHE_MS = 60 * 1000;
const cache = new Map(); // ponytail: per-process cache; one iisnode process (web.config). Move to Redis if scaled out.

const ACCOUNT_SQL = {
  admin: `SELECT a.admin_id AS id, a.role_id, a.company_id, a.mobile_no, a.active_status, a.sessions_valid_after,
                 a.is_superadmin, CAST(NULL AS INT) AS region_id, c.is_verified, c.is_paid
          FROM dbo.admin_login a JOIN order_book.company c ON c.company_id = a.company_id
          WHERE a.admin_id = @id`,
  employee: `SELECT e.emp_id AS id, e.role_id, e.company_id, e.emp_mobile AS mobile_no, e.active_status, e.sessions_valid_after,
                    CAST(0 AS BIT) AS is_superadmin, e.region_id, c.is_verified, c.is_paid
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
  // active_status 0 = active; company is_verified 0 = verified by superadmin.
  if (!acct || acct.active_status !== 0 || acct.is_verified !== 0) {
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
  };
  const store = als.getStore();
  if (store) Object.assign(store, { user_id: req.user.id, company_id: req.user.company_id });
  // Business gate: a company the superadmin disabled (is_paid = 0) can still
  // read and export, but not write. NULL (never set) is allowed.
  if (acct.is_paid === 0 && WRITE_METHODS.has(req.method)) {
    throw new HttpError(403, 'Your subscription is inactive. Please contact support.', 'SUBSCRIPTION_INACTIVE');
  }
  next();
}

// requireRole('admin') | requireRole('employee') | requireRole('admin', 'employee')
// 'employee' covers field roles 2 (sales) and 3 (distributor/godown staff).
const requireRole = (...kinds) => (req, res, next) => (kinds.includes(req.user.kind) ? next() : next(forbidden()));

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

module.exports = { requireAuth, requireRole, requireSuperadmin, selfOrAdmin, forgetAccount, forgetAll, accountState };
