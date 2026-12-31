// The in-app inbox (migration 027; FEATURE_PLAN.md Phase 7). A notification
// is a row the app lists, a live-feed nudge to open screens, and a push (FCM,
// migration 044) to the recipients' phones when FIREBASE_SERVICE_ACCOUNT is
// set. Never fails the action that caused it: an error is logged and the
// action goes on.
const axios = require('axios');
const jwt = require('jsonwebtoken');
const config = require('../config');
const { sql, getPool } = require('../db');
const { logger } = require('../logger');
const live = require('./live');

/**
 * n: { company_id, to: 'admin' | { kind, id }, type, title, body?,
 * ref_type?, ref_id? }. Call after the document's transaction committed.
 */
async function notify(n) {
  try {
    const one = n.to !== 'admin';
    const pool = await getPool();
    await pool.request().input('cid', sql.NVarChar(30), n.company_id)
      .input('kind', sql.NVarChar(10), one ? n.to.kind : 'admin').input('rid', sql.Int, one ? n.to.id : null)
      .input('type', sql.NVarChar(30), n.type).input('title', sql.NVarChar(100), n.title.slice(0, 100))
      .input('body', sql.NVarChar(300), n.body ? n.body.slice(0, 300) : null)
      .input('rt', sql.NVarChar(15), n.ref_type ?? null).input('rid2', sql.Int, n.ref_id ?? null)
      .query(`INSERT INTO order_book.notifications (company_id, recipient_kind, recipient_id, type, title, body, ref_type, ref_id)
              VALUES (@cid, @kind, @rid, @type, @title, @body, @rt, @rid2)`);
    live.publish(n.company_id, { type: 'notification', kind: n.type, ref_type: n.ref_type ?? null, ref_id: n.ref_id ?? null }, n.to);
    // Not awaited: the request that caused it shouldn't wait on Google.
    if (config.firebase) {
      pushTo(pool, n, one).catch(err => logger.warn({ type: n.type, status: err.response?.status, reason: err.response?.data?.error ?? err.message }, 'push failed'));
    }
  } catch (err) {
    logger.error({ err, type: n.type }, 'notification failed');
  }
}

// The recipients' phones: signed in to an account that is still active.
async function pushTo(pool, n, one) {
  const r = await pool.request().input('cid', sql.NVarChar(30), n.company_id)
    .input('kind', sql.NVarChar(10), one ? n.to.kind : 'admin').input('rid', sql.Int, one ? n.to.id : null).query(`
      SELECT t.token FROM order_book.push_tokens t
      LEFT JOIN dbo.admin_login a ON t.recipient_kind = 'admin' AND a.admin_id = t.recipient_id
      LEFT JOIN dbo.employee_login e ON t.recipient_kind = 'employee' AND e.emp_id = t.recipient_id
      WHERE t.company_id = @cid AND t.recipient_kind = @kind AND (@rid IS NULL OR t.recipient_id = @rid)
        AND COALESCE(a.active_status, e.active_status) = 0`);
  const dead = await push(r.recordset.map(t => t.token), n.title.slice(0, 100), n.body ? n.body.slice(0, 300) : null);
  if (!dead.length) return;
  const del = pool.request();
  dead.forEach((t, i) => del.input(`t${i}`, sql.VarChar(400), t));
  await del.query(`DELETE FROM order_book.push_tokens WHERE token IN (${dead.map((_, i) => `@t${i}`).join(', ')})`);
}

const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
const bearers = new WeakMap(); // service account -> { token, until }

// A Google OAuth token for FCM, signed with the service-account key; kept until 5 min before it expires.
async function accessToken(sa) {
  const hit = bearers.get(sa);
  if (hit && Date.now() < hit.until) return hit.token;
  const now = Math.floor(Date.now() / 1000);
  const assertion = jwt.sign({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: GOOGLE_TOKEN_URL, iat: now, exp: now + 3600 }, sa.private_key, { algorithm: 'RS256' });
  const { data } = await axios.post(GOOGLE_TOKEN_URL,
    new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }), { timeout: 10000 });
  bearers.set(sa, { token: data.access_token, until: Date.now() + (data.expires_in - 300) * 1000 });
  return data.access_token;
}

// One notification to each FCM token (HTTP v1). Returns the tokens FCM says
// are gone (404 UNREGISTERED: app removed or signed out), for the caller to forget.
async function push(tokens, title, body) {
  const sa = config.firebase;
  if (!sa || !tokens.length) return [];
  const headers = { Authorization: `Bearer ${await accessToken(sa)}` };
  const url = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
  const dead = [];
  await Promise.all(tokens.map(token => axios.post(url, { message: { token, notification: body ? { title, body } : { title } } },
    { headers, timeout: 10000 }).catch(err => {
    if (err.response?.status === 404) dead.push(token);
    else logger.warn({ status: err.response?.status, reason: err.response?.data?.error ?? err.message }, 'push failed');
  })));
  return dead;
}

module.exports = { notify, push };
