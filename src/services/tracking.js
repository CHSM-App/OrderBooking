// Live location of field staff while punched in (migration 013).
// The app sends a point every few minutes from a foreground service; points
// buffered offline arrive in one batch. Nothing is stored outside an open
// check-in: off duty is never tracked.
const { sql, getPool, withTransaction } = require('../db');
const { clientTimeIst } = require('../lib/dates');

// Returns { tracking, accepted }. tracking=false tells the app the employee is
// no longer punched in on the server, so it should stop its tracker.
async function record(user, points) {
  const pool = await getPool();
  const r = await pool.request().input('emp', sql.Int, user.id).query(`
    SELECT TOP 1 in_out_id, checkIn FROM dbo.employee_checkin
    WHERE emp_id = @emp AND checkOut IS NULL ORDER BY checkIn DESC`);
  const open = r.recordset[0];
  if (!open) return { tracking: false, accepted: 0 };

  // Points from before this check-in (an old offline buffer) are dropped.
  const rows = points
    .map(p => ({ ...p, at: clientTimeIst(p.recorded_at) }))
    .filter(p => p.at >= open.checkIn);
  if (rows.length) {
    await withTransaction(async tx => {
      for (const p of rows) {
        await tx.request()
          .input('emp', sql.Int, user.id).input('cid', sql.NVarChar(30), user.company_id)
          .input('io', sql.Int, open.in_out_id)
          .input('lat', sql.Decimal(10, 7), p.latitude).input('lng', sql.Decimal(10, 7), p.longitude)
          .input('acc', sql.Decimal(8, 2), p.accuracy)
          .input('at', sql.DateTime2, p.at)
          .query(`INSERT INTO dbo.employee_tracking (emp_id, company_id, in_out_id, latitude, longitude, accuracy_m, recorded_at)
                  VALUES (@emp, @cid, @io, @lat, @lng, @acc, @at)`);
      }
    });
  }
  return { tracking: true, accepted: rows.length };
}

// Everyone punched in right now, at their latest known point: the newest of
// a tracking ping, a shop visit, or (before either) the check-in itself.
async function live(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT e.emp_id, e.emp_name, e.emp_mobile, e.role_id, ec.in_out_id, ec.checkIn AS checked_in_at,
           COALESCE(p.latitude, ec.checkin_latitude)  AS latitude,
           COALESCE(p.longitude, ec.checkin_longitude) AS longitude,
           COALESCE(p.at, ec.checkIn)                  AS last_seen,
           p.accuracy_m,
           COALESCE(p.source, 'check_in')              AS source
    FROM dbo.employee_checkin ec
    JOIN dbo.employee_login e ON e.emp_id = ec.emp_id
    OUTER APPLY (
      SELECT TOP 1 x.latitude, x.longitude, x.at, x.accuracy_m, x.source FROM (
        SELECT t.latitude, t.longitude, t.recorded_at AS at, t.accuracy_m, 'tracking' AS source
        FROM dbo.employee_tracking t WHERE t.in_out_id = ec.in_out_id
        UNION ALL
        SELECT l.latitude, l.longitude, l.punchIn, l.accuracy, 'visit'
        FROM dbo.employee_location l WHERE l.emp_id = ec.emp_id AND l.punchIn >= ec.checkIn
      ) x ORDER BY x.at DESC
    ) p
    WHERE ec.checkOut IS NULL AND e.company_id = @cid AND e.active_status = 0
    ORDER BY e.emp_name`);
  return r.recordset;
}

module.exports = { record, live };
