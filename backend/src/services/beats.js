// Beats: route plans (FEATURE_PLAN.md Phase 9, migration 030). A beat is a
// round of shops in visiting order that one SO or ASM walks on chosen
// weekdays. The SO's home shows today's beat; the report compares planned
// shops with visits (employee_location) and orders, per person and day.
// Dates are IST business dates; visits and orders are stored in IST wall time.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');
const { assertOwned, assertOutletType } = require('./scope');

const todayIst = () => nowIst().toISOString().slice(0, 10);
// Monday = bit 0 ... Sunday = bit 6.
const bitOf = date => 1 << ((new Date(`${date}T00:00:00Z`).getUTCDay() + 6) % 7);
const MAX_REPORT_DAYS = 62;

async function shopsOf(requester, beatIds) {
  if (!beatIds.length) return new Map();
  const req = requester.request();
  const names = beatIds.map((id, i) => { req.input(`b${i}`, sql.Int, id); return `@b${i}`; });
  const r = await req.query(`
    SELECT bs.beat_id, bs.seq, s.shop_id, s.shop_name, s.address, s.owner_name, s.mobile_no, s.latitude, s.longitude, s.active_status
    FROM order_book.beat_shops bs JOIN dbo.shop_details s ON s.shop_id = bs.shop_id
    WHERE bs.beat_id IN (${names.join(',')}) ORDER BY bs.beat_id, bs.seq`);
  const out = new Map();
  for (const { beat_id: b, ...s } of r.recordset) {
    if (!out.has(b)) out.set(b, []);
    if (s.active_status === 0) out.get(b).push(s);
  }
  return out;
}

// Admin: every beat with its shops.
async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT b.beat_id, b.name, b.employee_id, e.emp_name, b.weekdays, b.is_active
    FROM order_book.beats b LEFT JOIN dbo.employee_login e ON e.emp_id = b.employee_id
    WHERE b.company_id = @cid ORDER BY b.name`);
  const shops = await shopsOf(pool, r.recordset.map(b => b.beat_id));
  return r.recordset.map(b => ({ ...b, shops: shops.get(b.beat_id) ?? [] }));
}

// b: { beat_id?, name, employee_id?, weekdays, shop_ids (in order), is_active }.
async function save(user, b) {
  const id = await withTransaction(async tx => {
    let role = null;
    if (b.employee_id) {
      await assertOwned(tx, 'employee', b.employee_id, user.company_id, 'employee');
      role = (await tx.request().input('id', sql.Int, b.employee_id)
        .query('SELECT role_id FROM dbo.employee_login WHERE emp_id = @id')).recordset[0].role_id;
    }
    if (new Set(b.shop_ids).size !== b.shop_ids.length) throw badRequest('A shop is in the beat twice.');
    for (const shopId of b.shop_ids) {
      const s = (await tx.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
        .query('SELECT type FROM dbo.shop_details WHERE shop_id = @id AND company_id = @cid AND active_status = 0')).recordset[0];
      if (!s) throw notFound(`Shop ${shopId} not found`);
      // An SO's beat has shops, an ASM's distributors (as their own work).
      if (role && s.type != null) assertOutletType({ kind: 'employee', role_id: role }, s.type);
    }
    const req = tx.request().input('cid', sql.NVarChar(30), user.company_id).input('name', sql.NVarChar(60), b.name)
      .input('emp', sql.Int, b.employee_id ?? null).input('days', sql.TinyInt, b.weekdays).input('active', sql.Bit, b.is_active !== false);
    let beatId = b.beat_id;
    if (beatId) {
      const r = await req.input('id', sql.Int, beatId).query(`
        UPDATE order_book.beats SET name = @name, employee_id = @emp, weekdays = @days, is_active = @active
        WHERE beat_id = @id AND company_id = @cid`);
      if (r.rowsAffected[0] !== 1) throw notFound('Beat not found');
      await tx.request().input('id', sql.Int, beatId).query('DELETE FROM order_book.beat_shops WHERE beat_id = @id');
    } else {
      beatId = (await req.query(`INSERT INTO order_book.beats (company_id, name, employee_id, weekdays, is_active)
        OUTPUT inserted.beat_id VALUES (@cid, @name, @emp, @days, @active)`)).recordset[0].beat_id;
    }
    for (const [i, shopId] of b.shop_ids.entries()) {
      await tx.request().input('b', sql.Int, beatId).input('s', sql.Int, shopId).input('seq', sql.Int, i + 1)
        .query('INSERT INTO order_book.beat_shops (beat_id, shop_id, seq) VALUES (@b, @s, @seq)');
    }
    return beatId;
  });
  await audit(user, 'beat.save', { entityId: id, label: b.name, newValues: { shops: b.shop_ids.length, weekdays: b.weekdays } });
  return id;
}

async function remove(user, id) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query('DELETE FROM order_book.beats OUTPUT deleted.name WHERE beat_id = @id AND company_id = @cid');
  if (!r.recordset.length) throw notFound('Beat not found');
  await audit(user, 'beat.delete', { entityId: id, label: r.recordset[0].name });
}

// The (shop, day) pairs this person visited and ordered at between from and to.
async function activity(requester, companyId, from, to, employeeId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('from', sql.Date, from)
    .input('to', sql.Date, to).input('emp', sql.Int, employeeId ?? null).query(`
      SELECT 'v' AS k, l.emp_id AS employee_id, l.shop_id, CONVERT(char(10), l.punchIn, 23) AS day
      FROM dbo.employee_location l JOIN dbo.employee_login e ON e.emp_id = l.emp_id
      WHERE e.company_id = @cid AND l.shop_id IS NOT NULL AND CAST(l.punchIn AS DATE) BETWEEN @from AND @to
        AND (@emp IS NULL OR l.emp_id = @emp)
      UNION
      SELECT 'o', o.employee_id, o.shop_id, CONVERT(char(10), o.order_date, 23)
      FROM order_book.orders o
      WHERE o.company_id = @cid AND o.cancelled_at IS NULL AND CAST(o.order_date AS DATE) BETWEEN @from AND @to
        AND (@emp IS NULL OR o.employee_id = @emp)`);
  const seen = new Set(r.recordset.map(a => `${a.k}|${a.employee_id}|${a.shop_id}|${a.day}`));
  return { rows: r.recordset, visited: (e, s, d) => seen.has(`v|${e}|${s}|${d}`), ordered: (e, s, d) => seen.has(`o|${e}|${s}|${d}`) };
}

// The field user's beats for today, shops in order, each marked visited / ordered.
async function today(user) {
  const pool = await getPool();
  const day = todayIst();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, user.id)
    .input('bit', sql.Int, bitOf(day)).query(`
      SELECT beat_id, name, weekdays FROM order_book.beats
      WHERE company_id = @cid AND employee_id = @emp AND is_active = 1 AND (weekdays & @bit) <> 0 ORDER BY name`);
  const shops = await shopsOf(pool, r.recordset.map(b => b.beat_id));
  const act = await activity(pool, user.company_id, day, day, user.id);
  return r.recordset.map(b => ({
    ...b, date: day,
    shops: (shops.get(b.beat_id) ?? []).map(s => ({ ...s, visited: act.visited(user.id, s.shop_id, day), ordered: act.ordered(user.id, s.shop_id, day) })),
  }));
}

// GET /api/reports/beats: per person and day, the planned shops, how many were
// visited and how many ordered (productive), and visits off the plan.
async function report(user, { from, to, employee_id: employeeId }) {
  const days = [];
  for (let d = new Date(`${from}T00:00:00Z`); d <= new Date(`${to}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
    days.push(d.toISOString().slice(0, 10));
  }
  if (days.length > MAX_REPORT_DAYS) throw badRequest(`At most ${MAX_REPORT_DAYS} days at a time`);
  const pool = await getPool();
  const beats = (await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, employeeId ?? null).query(`
    SELECT b.beat_id, b.name, b.employee_id, e.emp_name, b.weekdays FROM order_book.beats b
    JOIN dbo.employee_login e ON e.emp_id = b.employee_id
    WHERE b.company_id = @cid AND b.is_active = 1 AND (@emp IS NULL OR b.employee_id = @emp)`)).recordset;
  const shops = await shopsOf(pool, beats.map(b => b.beat_id));
  const act = await activity(pool, user.company_id, from, to, employeeId);
  const rows = [];
  for (const day of days) {
    const bit = bitOf(day);
    const byEmp = new Map();
    for (const b of beats) {
      if (!(b.weekdays & bit)) continue;
      const row = byEmp.get(b.employee_id) ?? { date: day, employee_id: b.employee_id, emp_name: b.emp_name, beats: [], planned: new Set() };
      row.beats.push(b.name);
      for (const s of shops.get(b.beat_id) ?? []) row.planned.add(s.shop_id);
      byEmp.set(b.employee_id, row);
    }
    for (const row of byEmp.values()) {
      const planned = [...row.planned];
      const offPlan = new Set(act.rows.filter(a => a.k === 'v' && a.day === day && a.employee_id === row.employee_id
        && !row.planned.has(a.shop_id)).map(a => a.shop_id));
      rows.push({
        date: day, employee_id: row.employee_id, emp_name: row.emp_name, beats: row.beats.join(', '),
        planned: planned.length,
        visited: planned.filter(s => act.visited(row.employee_id, s, day)).length,
        productive: planned.filter(s => act.ordered(row.employee_id, s, day)).length,
        off_plan_visits: offPlan.size,
      });
    }
  }
  return { from, to, rows };
}

module.exports = { list, save, remove, today, report, bitOf };
