// Check-in / check-out and attendance reports. Replaces sp_employee_checkin
// and the auto-checkout job that lived in app.js.
const { sql, getPool, withTransaction } = require('../db');
const { logger } = require('../logger');
const { nowIst } = require('../lib/dates');
const { routeSummary } = require('../lib/geo');
const { assertOwned } = require('./scope');

async function openCheckin(requester, empId, lock = false) {
  const r = await requester.request().input('emp', sql.Int, empId).query(`
    SELECT TOP 1 in_out_id, checkIn, checkin_latitude, checkin_longitude
    FROM dbo.employee_checkin ${lock ? 'WITH (UPDLOCK, HOLDLOCK)' : ''}
    WHERE emp_id = @emp AND checkOut IS NULL ORDER BY checkIn DESC`);
  return r.recordset[0] || null;
}

// Responses keep the legacy { success, message } shape the app reads.
async function checkIn(empId, lat, lng) {
  return withTransaction(async tx => {
    if (await openCheckin(tx, empId, true)) return { success: 1, message: 'Already checked in' };
    // in_out_id is app-assigned (no IDENTITY on this legacy table). The range
    // lock serialises concurrent check-ins so two cannot take the same id.
    await tx.request().input('emp', sql.Int, empId)
      .input('lat', sql.Decimal(10, 7), lat).input('lng', sql.Decimal(10, 7), lng)
      .input('at', sql.DateTime, nowIst())
      .query(`
        DECLARE @next INT = (SELECT ISNULL(MAX(in_out_id), 0) + 1 FROM dbo.employee_checkin WITH (UPDLOCK, HOLDLOCK));
        INSERT INTO dbo.employee_checkin (in_out_id, emp_id, checkin_status, checkin_latitude, checkin_longitude, checkIn)
        VALUES (@next, @emp, 1, @lat, @lng, @at)`);
    return { success: 1, message: 'Checked in successfully' };
  });
}

// Shop visits and background tracking pings (migration 013) of this check-in,
// in time order. Pings make the distance follow the real route between shops.
async function routePoints(pool, empId, open) {
  const r = await pool.request().input('emp', sql.Int, empId).input('since', sql.DateTime2, open.checkIn)
    .input('io', sql.Int, open.in_out_id).query(`
      SELECT lat, lng FROM (
        SELECT latitude AS lat, longitude AS lng, punchIn AS at FROM dbo.employee_location
        WHERE emp_id = @emp AND punchIn >= @since
        UNION ALL
        SELECT latitude, longitude, recorded_at FROM dbo.employee_tracking WHERE in_out_id = @io
      ) p ORDER BY at`);
  return r.recordset;
}

// The Google call happens outside the transaction; if it fails the check-out
// still succeeds with no distance (logged) — a maps outage must not stop
// people from ending their day.
async function closeCheckin(pool, empId, open, lat, lng) {
  const points = [{ lat: open.checkin_latitude, lng: open.checkin_longitude },
    ...(await routePoints(pool, empId, open))];
  if (lat != null && lng != null) points.push({ lat, lng });
  let route = { distanceKm: 0, polyline: null };
  try {
    route = await routeSummary(points);
  } catch (err) {
    logger.error({ err, emp_id: empId }, 'route distance failed; checking out without distance');
  }
  const last = points[points.length - 1];
  const r = await pool.request().input('id', sql.Int, open.in_out_id)
    .input('lat', sql.Decimal(10, 7), last.lat).input('lng', sql.Decimal(10, 7), last.lng)
    .input('km', sql.Decimal(10, 6), Math.round(route.distanceKm * 1e6) / 1e6)
    .input('poly', sql.NVarChar(sql.MAX), route.polyline)
    .input('at', sql.DateTime, nowIst())
    .query(`UPDATE dbo.employee_checkin
            SET checkOut = @at, checkin_status = 0, checkout_latitude = @lat, checkout_longitude = @lng,
                total_distance_km = @km, polyline = @poly
            WHERE in_out_id = @id AND checkOut IS NULL`);
  return r.rowsAffected[0] === 1;
}

async function checkOut(empId, lat, lng) {
  const pool = await getPool();
  const open = await openCheckin(pool, empId);
  // success: 0 on BOTH outcomes is the legacy contract the app was built on.
  if (!open || !(await closeCheckin(pool, empId, open, lat, lng))) {
    return { success: 0, message: 'Not checked in yet or already checked out' };
  }
  return { success: 0, message: 'Checked out successfully' };
}

// Daily job: close every still-open check-in at the employee's last known point.
async function autoCheckoutAll() {
  const pool = await getPool();
  const r = await pool.request().query(`
    SELECT emp_id, in_out_id, checkIn, checkin_latitude, checkin_longitude
    FROM dbo.employee_checkin WHERE checkOut IS NULL`);
  let closed = 0;
  for (const open of r.recordset) {
    try {
      if (await closeCheckin(pool, open.emp_id, open, null, null)) closed++;
    } catch (err) {
      logger.error({ err, emp_id: open.emp_id }, 'auto checkout failed');
    }
  }
  return closed;
}

async function today(empId) {
  const pool = await getPool();
  const r = await pool.request().input('emp', sql.Int, empId).query(`
    SELECT TOP 1 in_out_id, emp_id, checkin_status, checkIn, checkOut
    FROM dbo.employee_checkin WHERE emp_id = @emp ORDER BY in_out_id DESC`);
  return r.recordset;
}

// Last 12 months of check-ins for one employee.
async function history(companyId, empId) {
  const pool = await getPool();
  await assertOwned(pool, 'employee', empId, companyId, 'employee');
  const r = await pool.request().input('emp', sql.Int, empId).input('since', sql.DateTime, new Date(nowIst().getTime() - 365 * 864e5))
    .query(`
      SELECT ec.in_out_id, ec.emp_id, ec.checkin_status, ec.checkin_latitude, ec.checkin_longitude,
             ec.checkout_latitude, ec.checkout_longitude, ec.checkIn, ec.checkOut, ec.total_distance_km,
             ec.polyline, el.joining_date
      FROM dbo.employee_checkin ec LEFT JOIN dbo.employee_login el ON el.emp_id = ec.emp_id
      WHERE ec.emp_id = @emp AND ec.checkIn >= @since ORDER BY ec.checkIn`);
  return r.recordset;
}

// Per employee per month: working days, hours, distance.
async function report(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT el.company_id, el.emp_id, el.emp_name, el.role_id,
           FORMAT(ec.checkIn, 'yyyy-MM') AS month,
           COUNT(DISTINCT CAST(ec.checkIn AS DATE)) AS total_working_days,
           ROUND(SUM(CASE WHEN ec.checkOut > ec.checkIn
                          THEN CAST(DATEDIFF(SECOND, ec.checkIn, ec.checkOut) AS BIGINT) ELSE 0 END) / 3600.0, 2) AS total_hours,
           ROUND(ISNULL(SUM(ec.total_distance_km), 0), 2) AS total_distance_km
    FROM dbo.employee_login el
    LEFT JOIN dbo.employee_checkin ec ON ec.emp_id = el.emp_id
    WHERE el.company_id = @cid
    GROUP BY el.company_id, el.emp_id, el.emp_name, el.role_id, FORMAT(ec.checkIn, 'yyyy-MM')
    ORDER BY el.emp_name`);
  return r.recordset;
}

module.exports = { checkIn, checkOut, autoCheckoutAll, today, history, report };
