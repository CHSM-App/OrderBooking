// The inbox and the live feed (FEATURE_PLAN.md Phase 7). Mounted on /api.
const express = require('express');
const config = require('../config');
const { sql, getPool } = require('../db');
const live = require('../lib/live');
const v = require('../lib/validate');

const router = express.Router();

// Mine: rows for me, and (admins) rows for all admins.
const MINE = `company_id = @cid AND recipient_kind = @kind
  AND (recipient_id = @id OR (recipient_kind = 'admin' AND recipient_id IS NULL))`;
const mine = (pool, user) => pool.request().input('cid', sql.NVarChar(30), user.company_id)
  .input('kind', sql.NVarChar(10), user.kind).input('id', sql.Int, user.id);

// Newest 100. Query: unread=1 for unread only.
router.get('/notifications', async (req, res) => {
  const pool = await getPool();
  const r = await mine(pool, req.user).input('unread', sql.Bit, req.query.unread === '1' ? 1 : 0).query(`
    SELECT TOP 100 notification_id, type, title, body, ref_type, ref_id, read_at, created_at
    FROM order_book.notifications WHERE ${MINE} AND (@unread = 0 OR read_at IS NULL)
    ORDER BY notification_id DESC`);
  res.json(r.recordset);
});

// Body: { ids?: [..] } (none = all of mine).
router.post('/notifications/read', async (req, res) => {
  const ids = req.body.ids;
  v.assert(ids !== undefined && v.arr(ids, 'ids', { max: 200 }), ...(Array.isArray(ids) ? ids.map((x, i) => v.id(x, `ids[${i}]`, { required: true })) : []));
  const pool = await getPool();
  const r = mine(pool, req.user);
  const list = Array.isArray(ids) ? ids.map(Number) : null;
  list?.forEach((x, i) => r.input(`n${i}`, sql.Int, x));
  await r.query(`UPDATE order_book.notifications SET read_at = SYSUTCDATETIME()
                 WHERE ${MINE} AND read_at IS NULL ${list?.length ? `AND notification_id IN (${list.map((_, i) => `@n${i}`).join(', ')})` : ''}`);
  res.json({ success: true });
});

// Body: { token } (this phone's FCM token): pushes go to whoever signed in on
// it last. { push: false }: the server can't push, the app keeps its own reminders.
router.post('/notifications/token', async (req, res) => {
  v.assert(v.str(req.body.token, 'token', { required: true, max: 400, pattern: /^[\w:.-]+$/ }));
  const pool = await getPool();
  await pool.request().input('t', sql.VarChar(400), req.body.token).input('cid', sql.NVarChar(30), req.user.company_id)
    .input('kind', sql.NVarChar(10), req.user.kind).input('id', sql.Int, req.user.id).query(`
      UPDATE order_book.push_tokens SET company_id = @cid, recipient_kind = @kind, recipient_id = @id, updated_at = SYSUTCDATETIME()
      WHERE token = @t;
      IF @@ROWCOUNT = 0 INSERT INTO order_book.push_tokens (token, company_id, recipient_kind, recipient_id) VALUES (@t, @cid, @kind, @id);`);
  res.json({ push: Boolean(config.firebase) });
});

// Server-Sent Events: { type } nudges while the screen is open. A comment
// every 25 s keeps proxies from closing it.
router.get('/events', (req, res) => {
  res.set({ 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache, no-transform', 'X-Accel-Buffering': 'no' });
  res.flushHeaders();
  res.write(': connected\n\n');
  const leave = live.subscribe(req.user, res);
  const beat = setInterval(() => res.write(': ping\n\n'), 25000);
  req.on('close', () => {
    clearInterval(beat);
    leave();
  });
});

module.exports = router;
