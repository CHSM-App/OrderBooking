// Reports, GST returns and the audit log (FEATURE_PLAN.md Phase 6). Admin.
// Mounted on /api.
const express = require('express');
const reports = require('../services/reports');
const beats = require('../services/beats');
const gst = require('../services/gst');
const { sql, getPool } = require('../db');
const v = require('../lib/validate');
const { requireRole } = require('../middleware/auth');
const { nowIst } = require('../lib/dates');

const router = express.Router();
const admin = requireRole('admin');
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };
const MONTH = { required: true, pattern: /^\d{4}-(0[1-9]|1[0-2])$/, patternMsg: 'must be YYYY-MM' };

// from / to default to this month so far.
function range(q) {
  v.assert(v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE));
  const today = nowIst().toISOString().slice(0, 10);
  return { from: v.blankToNull(q.from) ?? `${today.slice(0, 8)}01`, to: v.blankToNull(q.to) ?? today };
}

// Beats (Phase 9): planned vs visited vs productive per person and day.
// Query: from, to (at most 62 days), employee_id.
router.get('/reports/beats', admin, async (req, res) => {
  v.assert(v.id(req.query.employee_id, 'employee_id'));
  res.json(await beats.report(req.user, {
    ...range(req.query), employee_id: v.isBlank(req.query.employee_id) ? null : Number(req.query.employee_id),
  }));
});

// Shop sales by distributor (Phase 9): admins, and ASMs for their region.
router.get('/reports/distributors', async (req, res, next) => {
  if (req.user.kind !== 'admin' && req.user.role_id !== 3) return requireRole('admin')(req, res, next);
  res.json(await reports.distributors(req.user, range(req.query)));
});

router.get('/reports/dashboard', admin, async (req, res) => {
  res.json(await reports.dashboard(req.user));
});

// Query: from, to, by (day | month | region | employee | shop | product).
router.get('/reports/sales', admin, async (req, res) => {
  v.assert(v.oneOf(req.query.by, 'by', ['day', 'month', 'region', 'employee', 'shop', 'product'], { required: true }));
  res.json(await reports.sales(req.user, { ...range(req.query), by: req.query.by }));
});

router.get('/reports/collections', admin, async (req, res) => {
  res.json(await reports.collections(req.user, range(req.query)));
});

router.get('/reports/profit', admin, async (req, res) => {
  res.json(await reports.profit(req.user, range(req.query)));
});

// GST returns for one month (409 GST_OFF without GST). Query: month (YYYY-MM).
router.get('/gst/pack', admin, async (req, res) => {
  v.assert(v.str(req.query.month, 'month', MONTH));
  res.json(await gst.pack(req.user, req.query.month));
});

// The month's purchases against the portal's GSTR-2B JSON (the file as downloaded).
router.post('/gst/gstr2b', admin, express.json({ limit: '5mb' }), async (req, res) => {
  v.assert(v.str(req.query.month, 'month', MONTH));
  res.json(await gst.gstr2b(req.user, req.query.month, req.body));
});

// The audit trail. Query: entity (an event prefix: invoice, stock...), from, to. Newest 500.
router.get('/audit', admin, async (req, res) => {
  const q = req.query;
  v.assert(v.str(q.entity, 'entity', { max: 30, pattern: /^[a-z_]+$/, patternMsg: 'is an event prefix like invoice' }));
  const { from, to } = range(q);
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), req.user.company_id)
    .input('entity', sql.NVarChar(31), v.isBlank(q.entity) ? null : `${q.entity}.%`)
    .input('from', sql.Date, from).input('to', sql.Date, to)
    .query(`SELECT TOP 500 a.id, a.event_type, a.entity_id, a.label, a.actor_kind, a.actor_id,
                   COALESCE(ad.admin_name, e.emp_name, a.actor_kind) AS actor_name, a.old_values, a.new_values, a.created_at
            FROM dbo.audit_logs a
            LEFT JOIN dbo.admin_login ad ON a.actor_kind = 'admin' AND ad.admin_id = a.actor_id
            LEFT JOIN dbo.employee_login e ON a.actor_kind = 'employee' AND e.emp_id = a.actor_id
            WHERE a.company_id = @cid AND (@entity IS NULL OR a.event_type LIKE @entity)
              AND CAST(DATEADD(MINUTE, 330, a.created_at) AS DATE) BETWEEN @from AND @to
            ORDER BY a.id DESC`);
  res.json(r.recordset);
});

module.exports = router;
