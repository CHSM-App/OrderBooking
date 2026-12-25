// Expense and travel-allowance claims (migration 026; FEATURE_PLAN.md Phase 6).
// Field staff (and admins in Field work) claim; the admin approves or rejects.
// A travel claim is paid on the day's check-in distance at the company's rate.
const { sql, getPool } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');

const isDuplicate = err => err.number === 2627 || err.number === 2601;
const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d ? String(d).slice(0, 10) : null);

// The travel allowance for an employee's day: { distance_km, rate_per_km, amount }.
async function travelAllowance(requester, companyId, employeeId, date) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('emp', sql.Int, employeeId)
    .input('date', sql.Date, date).query(`
      SELECT (SELECT ta_rate_per_km FROM order_book.company WHERE company_id = @cid) AS rate,
             (SELECT ISNULL(SUM(total_distance_km), 0) FROM dbo.employee_checkin
              WHERE emp_id = @emp AND CAST(checkIn AS DATE) = @date) AS km`);
  const { rate, km } = r.recordset[0];
  const rate2 = rate == null ? null : Number(rate);
  return {
    distance_km: Math.round(Number(km) * 100) / 100, rate_per_km: rate2,
    amount: rate2 == null ? null : Math.round(Number(km) * rate2 * 100) / 100,
  };
}

/**
 * b: { claim_date, type, amount?, description?, bill_url?, client_claim_id? }.
 * Travel: the amount is worked out here (400 TA_RATE_NOT_SET / NO_DISTANCE).
 * Returns { claimId, created }.
 */
async function create(user, b) {
  const pool = await getPool();
  if (b.client_claim_id) {
    const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('c', sql.NVarChar(64), b.client_claim_id)
      .query('SELECT claim_id FROM order_book.expense_claims WHERE company_id = @cid AND client_claim_id = @c');
    if (r.recordset[0]) return { claimId: r.recordset[0].claim_id, created: false };
  }
  let amount = b.amount;
  let ta = null;
  if (b.type === 'travel') {
    ta = await travelAllowance(pool, user.company_id, user.id, b.claim_date);
    if (ta.rate_per_km == null) throw badRequest('The travel rate per km is not set in Company settings.', 'TA_RATE_NOT_SET');
    if (!ta.amount) throw badRequest('No distance was recorded for that day.', 'NO_DISTANCE');
    amount = ta.amount;
  } else if (!(amount > 0)) {
    throw badRequest('amount is required');
  }
  let claimId;
  try {
    const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, user.id)
      .input('date', sql.Date, b.claim_date).input('type', sql.NVarChar(10), b.type).input('amount', sql.Decimal(10, 2), amount)
      .input('km', sql.Decimal(10, 2), ta?.distance_km ?? null).input('rate', sql.Decimal(6, 2), ta?.rate_per_km ?? null)
      .input('desc', sql.NVarChar(200), b.description ?? null).input('bill', sql.NVarChar(500), b.bill_url ?? null)
      .input('client', sql.NVarChar(64), b.client_claim_id ?? null).query(`
        INSERT INTO order_book.expense_claims (company_id, employee_id, claim_date, type, amount, distance_km, rate_per_km,
          description, bill_url, client_claim_id)
        OUTPUT inserted.claim_id VALUES (@cid, @emp, @date, @type, @amount, @km, @rate, @desc, @bill, @client)`);
    claimId = r.recordset[0].claim_id;
  } catch (err) {
    if (isDuplicate(err)) throw conflict('A travel claim for that day already exists.', 'CLAIM_EXISTS');
    throw err;
  }
  await audit(user, 'expense.create', { entityId: claimId, newValues: { type: b.type, amount } });
  return { claimId, created: true };
}

// q: { status, employee_id, from, to }. Employees see their own.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : q.employee_id ?? null)
    .input('status', sql.NVarChar(10), q.status ?? null).input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .query(`SELECT TOP 1000 c.claim_id, c.employee_id, e.emp_name, c.claim_date, c.type, c.amount, c.distance_km, c.rate_per_km,
                   c.description, c.bill_url, c.status, c.note, c.decided_at, c.created_at
            FROM order_book.expense_claims c JOIN dbo.employee_login e ON e.emp_id = c.employee_id
            WHERE c.company_id = @cid AND (@emp IS NULL OR c.employee_id = @emp) AND (@status IS NULL OR c.status = @status)
              AND (@from IS NULL OR c.claim_date >= @from) AND (@to IS NULL OR c.claim_date <= @to)
            ORDER BY c.claim_date DESC, c.claim_id DESC`);
  return r.recordset.map(c => ({ ...c, claim_date: iso(c.claim_date) }));
}

// Admin: approve or reject a pending claim, with an optional note.
async function decide(user, claimId, status, note) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, claimId).input('cid', sql.NVarChar(30), user.company_id)
    .input('status', sql.NVarChar(10), status).input('by', sql.Int, user.id).input('note', sql.NVarChar(200), note ?? null)
    .query(`UPDATE order_book.expense_claims SET status = @status, approved_by = @by, decided_at = SYSUTCDATETIME(), note = @note
            WHERE claim_id = @id AND company_id = @cid AND status = 'pending'`);
  if (r.rowsAffected[0] !== 1) throw notFound('Claim not found or already decided');
  await audit(user, status === 'approved' ? 'expense.approve' : 'expense.reject', { entityId: claimId, newValues: { note: note ?? null } });
}

const travelFor = async (user, date) => travelAllowance(await getPool(), user.company_id, user.id, date);

module.exports = { travelAllowance, travelFor, create, list, decide };
