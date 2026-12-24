// The in-app inbox (migration 027; FEATURE_PLAN.md Phase 7). A notification
// is a row the app lists, plus a live-feed nudge to open screens. Never fails
// the action that caused it: an error is logged and the action goes on.
// ponytail: no push (FCM) yet; add it here once the Firebase project exists.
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
  } catch (err) {
    logger.error({ err, type: n.type }, 'notification failed');
  }
}

module.exports = { notify };
