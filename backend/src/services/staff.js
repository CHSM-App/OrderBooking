// Staff who do not use the app (office, godown, drivers) and the admin's
// daily attendance register for them (migration 036). SOs and ASMs are not
// here: they check in themselves (services/attendance.js).
const { sql, getPool, withTransaction } = require('../db');
const { notFound } = require('../lib/errors');
const { assertOwned } = require('./scope');
const { bounds } = require('./targets');

async function create(companyId, b) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('name', sql.NVarChar(50), b.staff_name)
    .input('des', sql.NVarChar(50), b.designation).input('m', sql.NVarChar(10), b.mobile)
    .query(`INSERT INTO order_book.staff (company_id, staff_name, designation, mobile)
            OUTPUT inserted.staff_id VALUES (@cid, @name, @des, @m)`);
  return r.recordset[0].staff_id;
}

async function update(companyId, staffId, b) {
  const pool = await getPool();
  await assertOwned(pool, 'staff', staffId, companyId);
  await pool.request().input('id', sql.Int, staffId).input('name', sql.NVarChar(50), b.staff_name)
    .input('des', sql.NVarChar(50), b.designation).input('m', sql.NVarChar(10), b.mobile).input('a', sql.Bit, b.active)
    .query('UPDATE order_book.staff SET staff_name = @name, designation = @des, mobile = @m, active = @a WHERE staff_id = @id');
}

// The register for one day: every active person, and anyone since made
// inactive who was marked that day. status null = not marked yet.
async function day(companyId, date) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('d', sql.Date, date).query(`
    SELECT s.staff_id, s.staff_name, s.designation, s.mobile, s.active, a.status
    FROM order_book.staff s
    LEFT JOIN order_book.staff_attendance a ON a.staff_id = s.staff_id AND a.att_date = @d
    WHERE s.company_id = @cid AND (s.active = 1 OR a.status IS NOT NULL)
    ORDER BY s.staff_name`);
  return { date, rows: r.recordset };
}

// marks: [{ staff_id, status }], status null clears that day's mark. Saving
// the register replaces those people's marks for the day.
async function mark(user, date, marks) {
  const byStaff = new Map(marks.map(m => [m.staff_id, m.status]));
  const ids = [...byStaff.keys()];
  const names = ids.map((_, i) => `@s${i}`).join(', ');
  const withIds = req => ids.reduce((q, id, i) => q.input(`s${i}`, sql.Int, id), req);
  await withTransaction(async tx => {
    const owned = (await withIds(tx.request()).input('cid', sql.NVarChar(30), user.company_id)
      .query(`SELECT COUNT(*) AS n FROM order_book.staff WHERE company_id = @cid AND staff_id IN (${names})`)).recordset[0].n;
    if (owned !== ids.length) throw notFound('Staff not found');
    await withIds(tx.request()).input('d', sql.Date, date)
      .query(`DELETE FROM order_book.staff_attendance WHERE att_date = @d AND staff_id IN (${names})`);
    const set = ids.filter(id => byStaff.get(id) != null);
    if (!set.length) return;
    const req = tx.request().input('d', sql.Date, date).input('by', sql.Int, user.id);
    set.forEach((id, i) => req.input(`i${i}`, sql.Int, id).input(`t${i}`, sql.VarChar(8), byStaff.get(id)));
    await req.query(`INSERT INTO order_book.staff_attendance (staff_id, att_date, status, marked_by)
      VALUES ${set.map((_, i) => `(@i${i}, @d, @t${i}, @by)`).join(', ')}`);
  });
}

// Per person for the month. Everyone is listed (inactive last), so this is
// also where the admin finds an inactive person to edit or bring back.
// days_worked counts a half day as 0.5.
async function report(companyId, month) {
  const { from, before } = bounds(month);
  const pool = await getPool();
  const count = s => `SUM(CASE WHEN a.status = '${s}' THEN 1 ELSE 0 END)`;
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .input('from', sql.Date, from).input('before', sql.Date, before).query(`
      SELECT s.staff_id, s.staff_name, s.designation, s.mobile, s.active,
             ${count('present')} AS present, ${count('half')} AS half, ${count('absent')} AS absent, ${count('leave')} AS [leave],
             ${count('present')} + ${count('half')} * 0.5 AS days_worked
      FROM order_book.staff s
      LEFT JOIN order_book.staff_attendance a ON a.staff_id = s.staff_id AND a.att_date >= @from AND a.att_date < @before
      WHERE s.company_id = @cid
      GROUP BY s.staff_id, s.staff_name, s.designation, s.mobile, s.active
      ORDER BY s.active DESC, s.staff_name`);
  return { month, rows: r.recordset.map(x => ({ ...x, days_worked: Number(x.days_worked) })) };
}

module.exports = { create, update, day, mark, report };
