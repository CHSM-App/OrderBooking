// Sign-in by WhatsApp OTP, sign-up, and refresh-token sessions.
// Replaces: ManageRefreshToken, sp_otp, sp_admin_login 'Insert'/'check_phone'
// and the unauthenticated /login/Createlogin (which issued tokens for any
// mobile number without an OTP).
const crypto = require('crypto');
const axios = require('axios');
const bcrypt = require('bcrypt');
const config = require('../config');
const { sql, getPool, withTransaction } = require('../db');
const { logger } = require('../logger');
const { HttpError, badRequest, conflict } = require('../lib/errors');
const tokens = require('../lib/tokens');
const { audit } = require('../lib/audit');
const { accountState, forgetAccount } = require('../middleware/auth');

const OTP_TTL_MS = 5 * 60 * 1000;
const OTP_MAX_PER_10_MIN = 3;
const OTP_MAX_ATTEMPTS = 5;            // per OTP
const LOCK_EVERY_FAILURES = 5;         // per number, across OTPs
const LOCK_BASE_MS = 15 * 60 * 1000;   // 15 min, doubling per lock
const LOCK_MAX_MS = 24 * 3600 * 1000;
const REUSE_GRACE_MS = 30 * 1000;
// A real bcrypt hash of a random value: compared against when there is no
// OTP row, so timing does not reveal whether one exists.
const DUMMY_HASH = bcrypt.hashSync(crypto.randomBytes(16).toString('hex'), 10);

// "+91 98765 43210", "098765...", "9876543210" -> "9876543210"; else null.
// (The old code skipped the 91 prefix only when absent and then rejected
// numbers that already had it.)
function normalizeMobile(input) {
  let d = String(input ?? '').replace(/\D/g, '');
  if (d.length === 12 && d.startsWith('91')) d = d.slice(2);
  else if (d.length === 11 && d.startsWith('0')) d = d.slice(1);
  return /^[6-9]\d{9}$/.test(d) ? d : null;
}

function requireMobile(input) {
  const m = normalizeMobile(input);
  if (!m) throw badRequest('Enter a valid 10-digit mobile number');
  return m;
}

// Profile in the shape the app's LoginInfo model reads (from login_user_vw).
const PROFILE_SQL = {
  admin: `SELECT a.admin_name AS name, r.role, c.company_id, c.gstin_no, c.company_name, c.is_verified, c.is_paid,
                 a.mobile_no, a.admin_id AS user_id, a.role_id, a.email, 0 AS region_id, a.active_status,
                 NULL AS joining_date, c.address, NULL AS checkin_status, a.is_superadmin
          FROM dbo.admin_login a
          JOIN order_book.company c ON c.company_id = a.company_id
          LEFT JOIN dbo.role r ON r.role_id = a.role_id`,
  employee: `SELECT e.emp_name AS name, r.role, c.company_id, c.gstin_no, c.company_name, c.is_verified, c.is_paid,
                    e.emp_mobile AS mobile_no, e.emp_id AS user_id, e.role_id, e.emp_email AS email, e.region_id,
                    e.active_status, e.joining_date, e.emp_address AS address,
                    (SELECT TOP 1 ec.checkin_status FROM dbo.employee_checkin ec WHERE ec.emp_id = e.emp_id ORDER BY ec.checkIn DESC) AS checkin_status,
                    NULL AS is_superadmin
             FROM dbo.employee_login e
             JOIN order_book.company c ON c.company_id = e.company_id
             LEFT JOIN dbo.role r ON r.role_id = e.role_id`,
};

async function profile(kind, id) {
  const pool = await getPool();
  const where = kind === 'admin' ? 'a.admin_id = @id' : 'e.emp_id = @id';
  const r = await pool.request().input('id', sql.Int, id).query(`${PROFILE_SQL[kind]} WHERE ${where}`);
  return r.recordset[0] || null;
}

// All accounts for a mobile. An admin mobile is unique; an employee mobile is
// unique per company only, so prefer the admin, then the newest employee.
async function accountsByMobile(mobile) {
  const pool = await getPool();
  const r = await pool.request().input('m', sql.NVarChar(50), mobile).query(`
    SELECT 'admin' AS kind, a.admin_id AS id, a.active_status, c.is_verified
    FROM dbo.admin_login a JOIN order_book.company c ON c.company_id = a.company_id WHERE a.mobile_no = @m
    UNION ALL
    SELECT 'employee', e.emp_id, e.active_status, c.is_verified
    FROM dbo.employee_login e JOIN order_book.company c ON c.company_id = e.company_id WHERE e.emp_mobile = @m
    ORDER BY kind, id DESC`);
  return r.recordset;
}

async function lockoutState(pool, mobile) {
  const r = await pool.request().input('m', sql.VarChar(15), mobile)
    .query('SELECT failed_count, lock_count, locked_until FROM order_book.auth_lockouts WHERE mobile_no = @m');
  return r.recordset[0] || null;
}

function throwIfLocked(lock) {
  if (lock && lock.locked_until && lock.locked_until.getTime() > Date.now()) {
    const retryAfter = Math.ceil((lock.locked_until.getTime() - Date.now()) / 1000);
    const err = new HttpError(423, 'Too many wrong codes. This number is temporarily locked.', 'LOCKED');
    err.retryAfter = retryAfter;
    throw err;
  }
}

// Meta WhatsApp Cloud API, with an approved AUTHENTICATION template
// ("{{1}} is your verification code." + copy-code button). Meta requires the
// code twice: once for the body and once for the button.
// Thrown errors carry Meta's reason but never the request config (an
// AxiosError's config holds the access token, and it would reach the logs).
async function sendWhatsAppOtp(mobile, otp) {
  const wa = config.whatsapp;
  if (!wa.token || !wa.phoneNumberId || !wa.template) {
    throw new Error('WhatsApp is not configured (WHATSAPP_ACCESS_TOKEN, WHATSAPP_PHONE_NUMBER_ID, WHATSAPP_OTP_TEMPLATE)');
  }
  let data;
  try {
    ({ data } = await axios.post(`https://graph.facebook.com/${wa.apiVersion}/${wa.phoneNumberId}/messages`, {
      messaging_product: 'whatsapp',
      recipient_type: 'individual',
      to: `91${mobile}`,
      type: 'template',
      template: {
        name: wa.template,
        language: { code: wa.language },
        components: [
          // Templates with a second body variable ("...your OTP code for {{2}}") get WHATSAPP_OTP_PURPOSE.
          { type: 'body', parameters: [otp, wa.purpose].filter(Boolean).map(text => ({ type: 'text', text })) },
          { type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: otp }] },
        ],
      },
    }, { timeout: 10000, headers: { Authorization: `Bearer ${wa.token}` } }));
  } catch (err) {
    const e = err.response && err.response.data && err.response.data.error;
    // eslint-disable-next-line preserve-caught-error -- the cause holds the token (see above)
    throw new Error(e
      ? `WhatsApp API ${err.response.status}: ${e.message}${e.error_data && e.error_data.details ? ` - ${e.error_data.details}` : ''} (code ${e.code}${e.error_subcode ? `/${e.error_subcode}` : ''}, fbtrace ${e.fbtrace_id})`
      : `WhatsApp API unreachable: ${err.code || err.message}`);
  }
  // Accepted for delivery; a later failure (e.g. number not on WhatsApp)
  // only shows up in Meta's delivery webhooks / WhatsApp Manager insights.
  const id = data && data.messages && data.messages[0] && data.messages[0].id;
  if (!id) throw new Error(`WhatsApp API gave no message id: ${JSON.stringify(data).slice(0, 300)}`);
  return id;
}

// Same response whether or not the number is registered (no enumeration);
// an unregistered number gets a sign-up token after verifying.
async function sendOtp(rawMobile) {
  const mobile = requireMobile(rawMobile);
  const pool = await getPool();
  throwIfLocked(await lockoutState(pool, mobile));

  const recent = await pool.request().input('m', sql.VarChar(15), mobile).query(`
    SELECT COUNT(*) AS n FROM order_book.otp_verification
    WHERE mobile_no = @m AND created_at > DATEADD(MINUTE, -10, SYSUTCDATETIME())`);
  if (recent.recordset[0].n >= OTP_MAX_PER_10_MIN) {
    throw new HttpError(429, 'Too many OTP requests. Try again in a few minutes.', 'RATE_LIMITED');
  }

  const isDemo = config.demo.mobiles.includes(mobile);
  const otp = isDemo ? config.demo.otp : String(crypto.randomInt(100000, 1000000));
  if (!isDemo && !config.isTest) {
    try {
      const messageId = await sendWhatsAppOtp(mobile, otp);
      logger.info({ messageId }, 'OTP sent via WhatsApp');
    } catch (err) {
      logger.error({ err: { message: err.message } }, 'OTP send failed');
      throw new HttpError(502, 'Could not send the OTP. Please try again.');
    }
  }
  await pool.request()
    .input('m', sql.VarChar(15), mobile)
    .input('h', sql.VarChar(255), await bcrypt.hash(otp, 10))
    .input('exp', sql.DateTime2, new Date(Date.now() + OTP_TTL_MS))
    // created_at/expires_at in UTC (the column default GETDATE() is server-local).
    .query(`INSERT INTO order_book.otp_verification (mobile_no, otp_hash, expires_at, attempts, is_verified, created_at)
            VALUES (@m, @h, @exp, 0, 0, SYSUTCDATETIME())`);
  return { status: 1, message: 'OTP sent successfully' };
}

async function recordFailure(pool, mobile, otpId) {
  if (otpId) {
    await pool.request().input('id', sql.Int, otpId)
      .query('UPDATE order_book.otp_verification SET attempts = attempts + 1 WHERE id = @id');
  }
  const r = await pool.request().input('m', sql.VarChar(15), mobile)
    .input('every', sql.Int, LOCK_EVERY_FAILURES).input('base', sql.BigInt, LOCK_BASE_MS).input('max', sql.BigInt, LOCK_MAX_MS)
    .query(`
      MERGE order_book.auth_lockouts WITH (HOLDLOCK) AS t
      USING (SELECT @m AS mobile_no) AS s ON t.mobile_no = s.mobile_no
      WHEN MATCHED THEN UPDATE SET failed_count = t.failed_count + 1
      WHEN NOT MATCHED THEN INSERT (mobile_no, failed_count) VALUES (@m, 1);
      UPDATE order_book.auth_lockouts
      SET locked_until = DATEADD(SECOND,
              CAST(CASE WHEN @base * POWER(CAST(2 AS BIGINT), lock_count) > @max THEN @max
                        ELSE @base * POWER(CAST(2 AS BIGINT), lock_count) END / 1000 AS INT), SYSUTCDATETIME()),
          lock_count = lock_count + 1
      OUTPUT inserted.locked_until
      WHERE mobile_no = @m AND failed_count % @every = 0;`);
  return r.recordset[0] ? r.recordset[0].locked_until : null;
}

// Checks the latest OTP for this number and uses it up; throws 400/423 on a
// wrong, expired or used-up code. Also used by the shop's ordering link
// (services/portal.js), which then opens a portal session, not an app one.
async function checkOtp(mobile, otp) {
  if (!/^\d{6}$/.test(String(otp ?? ''))) throw badRequest('Enter the 6-digit OTP');
  const pool = await getPool();
  throwIfLocked(await lockoutState(pool, mobile));

  const r = await pool.request().input('m', sql.VarChar(15), mobile).query(`
    SELECT TOP 1 id, otp_hash, expires_at, attempts FROM order_book.otp_verification
    WHERE mobile_no = @m ORDER BY created_at DESC, id DESC`);
  const row = r.recordset[0];
  const usable = row && row.expires_at.getTime() > Date.now() && row.attempts < OTP_MAX_ATTEMPTS;
  const match = await bcrypt.compare(String(otp), usable ? row.otp_hash : DUMMY_HASH);
  if (!usable || !match) {
    const lockedUntil = await recordFailure(pool, mobile, row && row.id);
    if (lockedUntil) {
      await audit({ kind: 'system' }, 'auth.locked', { label: mobile.replace(/\d(?=\d{4})/g, '*') });
      throwIfLocked({ locked_until: lockedUntil });
    }
    const message = !row ? 'Please request an OTP first.'
      : row.expires_at.getTime() <= Date.now() ? 'This OTP has expired. Please request a new one.'
        : row.attempts >= OTP_MAX_ATTEMPTS ? 'Too many attempts. Please request a new OTP.'
          : 'Invalid OTP';
    throw new HttpError(400, message, 'OTP_INVALID');
  }

  await pool.request().input('m', sql.VarChar(15), mobile).query(`
    DELETE FROM order_book.otp_verification WHERE mobile_no = @m;
    DELETE FROM order_book.auth_lockouts WHERE mobile_no = @m;`);
}

async function verifyOtp(rawMobile, otp, deviceInfo) {
  const mobile = requireMobile(rawMobile);
  await checkOtp(mobile, otp);

  const accounts = await accountsByMobile(mobile);
  // Company verification (is_verified) is informational only: it never blocks sign-in.
  const usableAccount = accounts.find(a => a.active_status === 0);
  if (!usableAccount) {
    if (accounts.length) throw new HttpError(403, 'This account is disabled.', 'ACCOUNT_DISABLED');
    return {
      status: 1,
      message: 'OTP verified successfully',
      registered: false,
      signupToken: tokens.signTyped('signup', { mobile }, '15m'),
    };
  }

  const user = await profile(usableAccount.kind, usableAccount.id);
  const session = await startSession(usableAccount.kind, user, deviceInfo);
  await audit({ kind: usableAccount.kind, id: user.user_id, company_id: user.company_id }, 'auth.login', { entityId: user.user_id });
  return { status: 1, message: 'OTP verified successfully', registered: true, ...session, user };
}

async function insertRefreshToken(req, { kind, userId, companyId, familyId, deviceInfo }) {
  const raw = tokens.newRefreshToken();
  await req
    .input('kind', sql.NVarChar(10), kind)
    .input('uid', sql.Int, userId)
    .input('cid', sql.NVarChar(30), companyId)
    .input('hash', sql.Char(64), tokens.hashToken(raw))
    .input('fam', sql.UniqueIdentifier, familyId)
    .input('dev', sql.NVarChar(500), deviceInfo ? String(deviceInfo).slice(0, 500) : null)
    .input('exp', sql.DateTime2, new Date(Date.now() + tokens.REFRESH_TTL_MS))
    .query(`INSERT INTO dbo.refresh_tokens (user_kind, user_id, company_id, token_hash, family_id, device_info, expires_at)
            VALUES (@kind, @uid, @cid, @hash, @fam, @dev, @exp)`);
  return raw;
}

async function startSession(kind, user, deviceInfo) {
  const pool = await getPool();
  const refreshToken = await insertRefreshToken(pool.request(), {
    kind, userId: user.user_id, companyId: user.company_id, familyId: crypto.randomUUID(), deviceInfo,
  });
  const accessToken = tokens.signAccess({ kind, id: user.user_id, role_id: user.role_id, company_id: user.company_id });
  return { accessToken, refreshToken, roleId: user.role_id, mobile: user.mobile_no };
}

const revokeFamily = (pool, familyId) => pool.request().input('fam', sql.UniqueIdentifier, familyId)
  .query('UPDATE dbo.refresh_tokens SET revoked_at = SYSUTCDATETIME() WHERE family_id = @fam AND revoked_at IS NULL');

const sessionExpired = () => new HttpError(401, 'Session expired. Please sign in again.', 'SESSION_EXPIRED');

// Rotates a refresh token. Presenting an already-rotated token (stolen copy
// or replay) revokes the whole login family — except within a short grace
// window, which covers a client that sent two refreshes at once.
async function refresh(rawToken) {
  if (typeof rawToken !== 'string' || !rawToken || rawToken.length > 200) throw sessionExpired();
  const pool = await getPool();
  const r = await pool.request().input('hash', sql.Char(64), tokens.hashToken(rawToken))
    .query('SELECT id, user_kind, user_id, company_id, family_id, device_info, expires_at, revoked_at FROM dbo.refresh_tokens WHERE token_hash = @hash');
  const row = r.recordset[0];
  if (!row) throw sessionExpired();
  if (row.revoked_at) {
    if (Date.now() - row.revoked_at.getTime() > REUSE_GRACE_MS) {
      await revokeFamily(pool, row.family_id);
      await audit({ kind: row.user_kind, id: row.user_id, company_id: row.company_id }, 'auth.token_reuse', { entityId: row.user_id });
    }
    throw sessionExpired();
  }
  if (row.expires_at.getTime() <= Date.now()) throw sessionExpired();

  forgetAccount(row.user_kind, row.user_id); // always re-check live state on refresh
  const acct = await accountState(row.user_kind, row.user_id);
  if (!acct || acct.active_status !== 0) {
    await revokeFamily(pool, row.family_id);
    throw new HttpError(401, 'This account is disabled.', 'ACCOUNT_DISABLED');
  }

  const refreshToken = await withTransaction(async tx => {
    const upd = await tx.request().input('id', sql.Int, row.id)
      .query('UPDATE dbo.refresh_tokens SET revoked_at = SYSUTCDATETIME() WHERE id = @id AND revoked_at IS NULL');
    if (upd.rowsAffected[0] !== 1) throw sessionExpired(); // lost a concurrent rotation
    return insertRefreshToken(tx.request(), {
      kind: row.user_kind, userId: row.user_id, companyId: acct.company_id, familyId: row.family_id, deviceInfo: row.device_info,
    });
  });
  const accessToken = tokens.signAccess({ kind: row.user_kind, id: row.user_id, role_id: acct.role_id, company_id: acct.company_id });
  return { accessToken, refreshToken, roleId: acct.role_id, mobile: acct.mobile_no };
}

async function logout(rawToken) {
  if (typeof rawToken === 'string' && rawToken && rawToken.length <= 200) {
    const pool = await getPool();
    const r = await pool.request().input('hash', sql.Char(64), tokens.hashToken(rawToken))
      .query('SELECT family_id FROM dbo.refresh_tokens WHERE token_hash = @hash');
    if (r.recordset[0]) await revokeFamily(pool, r.recordset[0].family_id);
  }
  return { success: true, message: 'Logout successful' };
}

// Sign-up of a new company + its owner admin, only with a verified-OTP signup
// token (the old /login/addAdminDetails accepted anyone). The owner is signed
// in straight away. The company starts unverified (is_verified = 1), which is
// only a flag for the superadmin panel: everything works before verification.
async function register(signupToken, body) {
  let payload;
  try {
    payload = tokens.verifyTyped('signup', signupToken || '');
  } catch {
    throw new HttpError(401, 'Your verification expired. Please verify your number again.', 'SIGNUP_TOKEN_INVALID');
  }
  const mobile = payload.mobile;
  const v = require('../lib/validate');
  v.assert(
    v.str(body.admin_name, 'admin_name', { required: true, max: 50 }),
    v.str(body.company_name, 'company_name', { required: true, max: 100 }),
    v.email(body.email, 'email'),
    v.str(body.address, 'address', { max: 250 }),
    v.str(body.gstin_no, 'gstin_no', { max: 20, pattern: /^[0-9A-Z]{15}$/i, patternMsg: 'gstin_no must be a 15-character GSTIN' }),
  );
  let result;
  try {
    result = await withTransaction(async tx => {
      // Serialise company-number generation: the range lock stops two sign-ups
      // from computing the same next C00001-style id.
      const next = await tx.request().query(`
        SELECT ISNULL(MAX(CAST(SUBSTRING(company_id, 2, 10) AS INT)), 0) + 1 AS n
        FROM order_book.company WITH (UPDLOCK, HOLDLOCK) WHERE company_id LIKE 'C%'`);
      const companyId = `C${String(next.recordset[0].n).padStart(5, '0')}`;
      await tx.request()
        .input('cid', sql.NVarChar(30), companyId)
        .input('name', sql.NVarChar(100), body.company_name.trim())
        .input('gst', sql.NVarChar(20), v.blankToNull(body.gstin_no)?.toUpperCase() ?? null)
        .input('addr', sql.NVarChar(250), v.blankToNull(body.address))
        .query(`INSERT INTO order_book.company (company_id, company_name, gstin_no, address, is_verified, active_status)
                VALUES (@cid, @name, @gst, @addr, 1, 0)`);
      const admin = await tx.request()
        .input('name', sql.NVarChar(50), v.titleCase(body.admin_name))
        .input('m', sql.NVarChar(50), mobile)
        .input('email', sql.NVarChar(50), v.blankToNull(body.email))
        .input('cid', sql.NVarChar(30), companyId)
        .query(`INSERT INTO dbo.admin_login (admin_name, mobile_no, email, role_id, company_id, active_status, is_superadmin)
                OUTPUT inserted.admin_id VALUES (@name, @m, @email, 1, @cid, 0, 1)`);
      return { admin_id: admin.recordset[0].admin_id, company_id: companyId };
    });
  } catch (err) {
    if (err.number === 2627 || err.number === 2601) throw conflict('This mobile number or email is already registered.', 'ALREADY_REGISTERED');
    throw err;
  }
  await audit({ kind: 'admin', id: result.admin_id, company_id: result.company_id }, 'auth.register', {
    entityId: result.company_id, label: body.company_name,
  });
  const user = await profile('admin', result.admin_id);
  const session = await startSession('admin', user, body.deviceDetails);
  return { success: true, ...result, message: 'Registration successful', registered: true, ...session, user };
}

// "Log out everywhere" for a user: access tokens issued before now stop working
// (sessions_valid_after, checked by requireAuth) and all refresh tokens are
// revoked. Used when a user is disabled, deleted, or their mobile changes.
async function endSessions(requester, kind, userId) {
  const table = kind === 'admin' ? 'dbo.admin_login' : 'dbo.employee_login';
  const col = kind === 'admin' ? 'admin_id' : 'emp_id';
  await requester.request().input('id', sql.Int, userId).input('kind', sql.NVarChar(10), kind).query(`
    UPDATE ${table} SET sessions_valid_after = SYSUTCDATETIME() WHERE ${col} = @id;
    UPDATE dbo.refresh_tokens SET revoked_at = SYSUTCDATETIME()
    WHERE user_kind = @kind AND user_id = @id AND revoked_at IS NULL;`);
  forgetAccount(kind, userId);
}

module.exports = { normalizeMobile, sendWhatsAppOtp, sendOtp, checkOtp, verifyOtp, refresh, logout, register, profile, endSessions };
