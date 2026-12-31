// Daily expenses (migration 043): a name and an amount, no approval. A field
// user (the owner in field mode too) adds and sees their own; the owner in
// the office adds theirs and sees the company's, theirs marked by_owner.
const { sql, getPool } = require('../db');
const { nowIst } = require('../lib/dates');

const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d);

// requireField made the owner in field mode an employee carrying admin_id.
const whose = user => (user.kind === 'employee'
  ? { emp: user.id, admin: user.admin_id ?? null }
  : { emp: null, admin: user.id });

// b: { title, amount, client_id? }, for today (IST). Returns { expenseId, created }.
async function create(user, b) {
  const { emp, admin } = whose(user);
  const pool = await getPool();
  if (b.client_id) {
    const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('c', sql.NVarChar(64), b.client_id)
      .query('SELECT expense_id FROM order_book.daily_expenses WHERE company_id = @cid AND client_id = @c');
    if (r.recordset[0]) return { expenseId: r.recordset[0].expense_id, created: false };
  }
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('date', sql.Date, nowIst().toISOString().slice(0, 10)).input('title', sql.NVarChar(100), b.title)
    .input('amount', sql.Decimal(10, 2), b.amount).input('emp', sql.Int, emp).input('admin', sql.Int, admin)
    .input('client', sql.NVarChar(64), b.client_id ?? null)
    .query(`INSERT INTO order_book.daily_expenses (company_id, expense_date, title, amount, employee_id, admin_id, client_id)
            OUTPUT inserted.expense_id VALUES (@cid, @date, @title, @amount, @emp, @admin, @client)`);
  return { expenseId: r.recordset[0].expense_id, created: true };
}

// q: { from, to } (YYYY-MM-DD). A field user's own, or (owner in the office)
// the company's. { expenses, titles }: titles are the names used before, most
// used first, from all dates (the add form's suggestions).
async function list(user, q = {}) {
  const { emp } = whose(user);
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, emp)
    .input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .query(`SELECT TOP 1000 x.expense_id, x.expense_date, x.title, x.amount, x.employee_id,
                   COALESCE(e.emp_name, a.admin_name) AS name, CAST(IIF(x.admin_id IS NULL, 0, 1) AS BIT) AS by_owner
            FROM order_book.daily_expenses x
            LEFT JOIN dbo.employee_login e ON e.emp_id = x.employee_id
            LEFT JOIN dbo.admin_login a ON a.admin_id = x.admin_id
            WHERE x.company_id = @cid AND (@emp IS NULL OR x.employee_id = @emp)
              AND (@from IS NULL OR x.expense_date >= @from) AND (@to IS NULL OR x.expense_date <= @to)
            ORDER BY x.expense_date DESC, x.expense_id DESC;
            SELECT TOP 200 x.title, COUNT(*) AS uses FROM order_book.daily_expenses x
            WHERE x.company_id = @cid AND (@emp IS NULL OR x.employee_id = @emp)
            GROUP BY x.title ORDER BY COUNT(*) DESC, x.title`);
  return {
    expenses: r.recordsets[0].map(x => ({ ...x, expense_date: iso(x.expense_date), amount: Number(x.amount) })),
    titles: r.recordsets[1].map(t => t.title),
  };
}

module.exports = { create, list };
