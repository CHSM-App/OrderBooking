// Field employees (role 2 = sales, 3 = distributor/godown). Replaces sp_employee_login.
const { sql, getPool, withTransaction } = require('../db');
const { notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');
const { assertOwned } = require('./scope');
const { endSessions } = require('./auth');

// Columns of order_book.employee_details_vw (what the app's EmployeeLogin reads).
const DETAILS_SQL = `
  SELECT e.emp_id, e.emp_name, e.emp_mobile, e.role_id, e.emp_address, e.emp_email, e.region_id, r.region_name,
         e.id_proof, e.joining_date, e.company_id, c.company_name, e.active_status, e.last_active_at, e.app_version,
         ISNULL((SELECT TOP 1 ec.checkin_status FROM dbo.employee_checkin ec
                 WHERE ec.emp_id = e.emp_id ORDER BY ec.checkIn DESC), 0) AS checkin_status
  FROM dbo.employee_login e
  LEFT JOIN dbo.region r ON r.region_id = e.region_id
  LEFT JOIN order_book.company c ON c.company_id = e.company_id`;

async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    // Admins' field accounts (migration 014) are not staff to manage.
    .query(`${DETAILS_SQL} WHERE e.company_id = @cid
            AND NOT EXISTS (SELECT 1 FROM dbo.admin_login a WHERE a.field_emp_id = e.emp_id)
            ORDER BY e.emp_id DESC`);
  return r.recordset;
}

async function get(companyId, empId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('id', sql.Int, empId)
    .query(`${DETAILS_SQL} WHERE e.company_id = @cid AND e.emp_id = @id`);
  if (!r.recordset.length) throw notFound('Employee not found');
  return r.recordset;
}

// Is this mobile already used by another employee of the company?
// status mirrors the legacy response: true when that employee is deactivated.
async function mobileInUse(companyId, mobile, excludeEmpId = 0) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .input('m', sql.NVarChar(50), mobile).input('ex', sql.Int, excludeEmpId).query(`
      SELECT TOP 1 active_status FROM dbo.employee_login
      WHERE company_id = @cid AND emp_mobile = @m AND emp_id <> @ex ORDER BY active_status`);
  const row = r.recordset[0];
  return { exists: Boolean(row), status: row ? row.active_status === 1 : false };
}

async function assertMobileFree(companyId, mobile, excludeEmpId) {
  if ((await mobileInUse(companyId, mobile, excludeEmpId)).exists) {
    throw conflict('Another employee already uses this mobile number.', 'MOBILE_IN_USE');
  }
}

// The plan's field-staff limit (migration 028): active SOs and ASMs, not admins' field accounts.
async function assertSeat(pool, companyId) {
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT (SELECT max_field_staff FROM order_book.company WHERE company_id = @cid) AS max,
           (SELECT COUNT(*) FROM dbo.employee_login WHERE company_id = @cid AND active_status = 0
              AND role_id IN (2, 3) AND emp_mobile IS NOT NULL) AS used`);
  const { max, used } = r.recordset[0];
  if (max != null && used >= max) {
    throw conflict(`Your plan allows ${max} field staff. Contact support to add more.`, 'PLAN_STAFF_LIMIT');
  }
}

async function create(user, b) {
  const pool = await getPool();
  await assertSeat(pool, user.company_id);
  if (b.region_id) await assertOwned(pool, 'region', b.region_id, user.company_id, 'region');
  await assertMobileFree(user.company_id, b.emp_mobile, 0);
  const r = await pool.request()
    .input('name', sql.NVarChar(50), b.emp_name).input('m', sql.NVarChar(50), b.emp_mobile)
    .input('role', sql.Int, b.role_id).input('addr', sql.NVarChar(50), b.emp_address)
    .input('email', sql.NVarChar(50), b.emp_email).input('region', sql.Int, b.region_id)
    .input('joined', sql.Date, nowIst()).input('cid', sql.NVarChar(30), user.company_id)
    .query(`INSERT INTO dbo.employee_login (emp_name, emp_mobile, role_id, emp_address, emp_email, region_id, active_status, joining_date, company_id)
            OUTPUT inserted.emp_id VALUES (@name, @m, @role, @addr, @email, @region, 0, @joined, @cid)`);
  const empId = r.recordset[0].emp_id;
  await audit(user, 'employee.create', { entityId: empId, label: b.emp_name });
  return empId;
}

// Partial update: absent fields keep their value (as the procedure's ISNULL
// did). Employees editing themselves may only send the profile fields (the
// route strips the rest).
async function update(user, empId, b) {
  const pool = await getPool();
  const cur = (await get(user.company_id, empId))[0];
  if (b.region_id) await assertOwned(pool, 'region', b.region_id, user.company_id, 'region');
  if (b.emp_mobile && b.emp_mobile !== cur.emp_mobile) await assertMobileFree(user.company_id, b.emp_mobile, empId);
  await withTransaction(async tx => {
    await tx.request().input('id', sql.Int, empId)
      .input('name', sql.NVarChar(50), b.emp_name ?? null).input('m', sql.NVarChar(50), b.emp_mobile ?? null)
      .input('role', sql.Int, b.role_id ?? null).input('addr', sql.NVarChar(50), b.emp_address ?? null)
      .input('email', sql.NVarChar(50), b.emp_email ?? null).input('region', sql.Int, b.region_id ?? null)
      .query(`UPDATE dbo.employee_login SET
                emp_name = ISNULL(@name, emp_name), emp_mobile = ISNULL(@m, emp_mobile), role_id = ISNULL(@role, role_id),
                emp_address = ISNULL(@addr, emp_address), emp_email = ISNULL(@email, emp_email), region_id = ISNULL(@region, region_id)
              WHERE emp_id = @id`);
    // New login identity or a different role: sign the old sessions out.
    if ((b.emp_mobile && b.emp_mobile !== cur.emp_mobile) || (b.role_id && b.role_id !== cur.role_id)) {
      await endSessions(tx, 'employee', empId);
    }
  });
  await audit(user, 'employee.update', { entityId: empId, label: b.emp_name || cur.emp_name });
}

// The app's "delete" toggles: deactivate, or re-activate a deactivated one.
async function toggleActive(user, empId) {
  const cur = (await get(user.company_id, empId))[0];
  const next = cur.active_status === 1 ? 0 : 1;
  if (next === 0) await assertSeat(await getPool(), user.company_id); // re-activating takes a seat
  await withTransaction(async tx => {
    await tx.request().input('id', sql.Int, empId).input('s', sql.Int, next)
      .input('d', sql.Date, next === 1 ? nowIst() : null)
      .query('UPDATE dbo.employee_login SET active_status = @s, deleted_date = @d WHERE emp_id = @id');
    if (next === 1) await endSessions(tx, 'employee', empId);
  });
  await audit(user, 'employee.toggle_active', { entityId: empId, label: cur.emp_name, newValues: { active_status: next } });
  return next;
}

async function setIdProof(user, empId, url) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, empId).input('cid', sql.NVarChar(30), user.company_id)
    .input('url', sql.NVarChar(sql.MAX), url)
    .query('UPDATE dbo.employee_login SET id_proof = @url WHERE emp_id = @id AND company_id = @cid');
  if (r.rowsAffected[0] !== 1) throw notFound('Employee not found');
  await audit(user, 'employee.id_proof', { entityId: empId });
}

module.exports = { list, get, mobileInUse, create, update, toggleActive, setIdProof };
