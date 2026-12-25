// Monthly targets and achievement (FEATURE_PLAN.md Phase 9, migration 031).
// Achievement is computed, never stored: invoices (active) while invoicing is
// on, else orders (not cancelled), in the employee's name and the month.
// A new outlet is a shop whose first order ever (not cancelled) falls in the
// month; it counts for whoever took that order.
const { sql, getPool, withTransaction } = require('../db');
const { notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { assertOwned } = require('./scope');

const bounds = month => {
  const [y, m] = month.split('-').map(Number);
  const next = m === 12 ? `${y + 1}-01` : `${y}-${String(m + 1).padStart(2, '0')}`;
  return { from: `${month}-01`, before: `${next}-01` };
};

// emp -> { value, pieces: Map(product_id -> pieces), new_outlets } for the month.
async function achievement(pool, companyId, month, employeeId = null) {
  const { from, before } = bounds(month);
  const co = (await pool.request().input('cid', sql.NVarChar(30), companyId)
    .query('SELECT invoicing_enabled FROM order_book.company WHERE company_id = @cid')).recordset[0];
  const req = () => pool.request().input('cid', sql.NVarChar(30), companyId).input('from', sql.Date, from)
    .input('before', sql.Date, before).input('emp', sql.Int, employeeId);
  const pieces = 'CASE WHEN x.qty_per_box > 0 THEN x.quantity * x.qty_per_box + x.loose_qty ELSE x.quantity END';
  const [value, lines] = co?.invoicing_enabled
    ? await Promise.all([
      req().query(`SELECT employee_id, SUM(total) AS value FROM order_book.invoices
        WHERE company_id = @cid AND status = 'active' AND invoice_date >= @from AND invoice_date < @before
          AND (@emp IS NULL OR employee_id = @emp) GROUP BY employee_id`),
      req().query(`SELECT i.employee_id, x.product_id, SUM(${pieces}) AS pieces
        FROM order_book.invoices i JOIN order_book.invoice_items x ON x.invoice_id = i.invoice_id
        WHERE i.company_id = @cid AND i.status = 'active' AND i.invoice_date >= @from AND i.invoice_date < @before
          AND (@emp IS NULL OR i.employee_id = @emp) GROUP BY i.employee_id, x.product_id`),
    ])
    : await Promise.all([
      req().query(`SELECT employee_id, SUM(total_price) AS value FROM order_book.orders
        WHERE company_id = @cid AND cancelled_at IS NULL AND order_date >= @from AND order_date < @before
          AND (@emp IS NULL OR employee_id = @emp) GROUP BY employee_id`),
      req().query(`SELECT o.employee_id, x.product_id, SUM(${pieces}) AS pieces
        FROM order_book.orders o JOIN order_book.order_items x ON x.order_id = o.order_id
        WHERE o.company_id = @cid AND o.cancelled_at IS NULL AND o.order_date >= @from AND o.order_date < @before
          AND (@emp IS NULL OR o.employee_id = @emp) GROUP BY o.employee_id, x.product_id`),
    ]);
  const outlets = await req().query(`
    SELECT f.employee_id, COUNT(*) AS n FROM (
      SELECT o.shop_id, o.employee_id, o.order_date,
             ROW_NUMBER() OVER (PARTITION BY o.shop_id ORDER BY o.order_date, o.order_id) AS rn
      FROM order_book.orders o WHERE o.company_id = @cid AND o.cancelled_at IS NULL) f
    WHERE f.rn = 1 AND f.order_date >= @from AND f.order_date < @before AND (@emp IS NULL OR f.employee_id = @emp)
    GROUP BY f.employee_id`);
  const out = new Map();
  const of = e => out.get(e) ?? out.set(e, { value: 0, pieces: new Map(), new_outlets: 0 }).get(e);
  for (const r of value.recordset) of(r.employee_id).value = Number(r.value);
  for (const r of lines.recordset) of(r.employee_id).pieces.set(r.product_id, Number(r.pieces));
  for (const r of outlets.recordset) of(r.employee_id).new_outlets = r.n;
  return { map: out, source: co?.invoicing_enabled ? 'invoices' : 'orders' };
}

async function targetsOf(pool, companyId, month, employeeId = null) {
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('m', sql.Char(7), month)
    .input('emp', sql.Int, employeeId).query(`
      SELECT t.target_id, t.employee_id, t.value_target, t.new_outlets_target, tp.product_id, tp.pieces_target, p.product_name
      FROM order_book.targets t
      LEFT JOIN order_book.target_products tp ON tp.target_id = t.target_id
      LEFT JOIN dbo.products p ON p.product_id = tp.product_id
      WHERE t.company_id = @cid AND t.month = @m AND (@emp IS NULL OR t.employee_id = @emp)`);
  const out = new Map();
  for (const x of r.recordset) {
    const t = out.get(x.employee_id) ?? {
      target_id: x.target_id, value_target: x.value_target == null ? null : Number(x.value_target),
      new_outlets_target: x.new_outlets_target, products: [],
    };
    if (x.product_id) t.products.push({ product_id: x.product_id, product_name: x.product_name, pieces_target: x.pieces_target });
    out.set(x.employee_id, t);
  }
  return out;
}

const row = (e, t, a) => ({
  employee_id: e.emp_id, emp_name: e.emp_name, role_id: e.role_id,
  target_id: t?.target_id ?? null, value_target: t?.value_target ?? null, new_outlets_target: t?.new_outlets_target ?? null,
  value: a?.value ?? 0, new_outlets: a?.new_outlets ?? 0,
  products: (t?.products ?? []).map(p => ({ ...p, pieces: a?.pieces.get(p.product_id) ?? 0 })),
});

// Admin: every active SO and ASM, with the month's target (if set) and achievement.
async function list(user, month) {
  const pool = await getPool();
  const staff = (await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT e.emp_id, e.emp_name, e.role_id FROM dbo.employee_login e
    WHERE e.company_id = @cid AND e.active_status = 0 AND e.role_id IN (2, 3)
      AND NOT EXISTS (SELECT 1 FROM dbo.admin_login a WHERE a.field_emp_id = e.emp_id)
    ORDER BY e.emp_name`)).recordset;
  const targets = await targetsOf(pool, user.company_id, month);
  const { map, source } = await achievement(pool, user.company_id, month);
  return { month, source, rows: staff.map(e => row(e, targets.get(e.emp_id), map.get(e.emp_id))) };
}

// The field user's own month.
async function mine(user, month) {
  const pool = await getPool();
  const e = (await pool.request().input('id', sql.Int, user.id)
    .query('SELECT emp_id, emp_name, role_id FROM dbo.employee_login WHERE emp_id = @id')).recordset[0];
  const targets = await targetsOf(pool, user.company_id, month, user.id);
  const { map, source } = await achievement(pool, user.company_id, month, user.id);
  return { month, source, ...row(e, targets.get(user.id), map.get(user.id)) };
}

// b: { employee_id, month, value_target, new_outlets_target, products: [{ product_id, pieces_target }] }.
async function save(user, b) {
  const id = await withTransaction(async tx => {
    await assertOwned(tx, 'employee', b.employee_id, user.company_id, 'employee');
    for (const p of b.products) await assertOwned(tx, 'product', p.product_id, user.company_id, 'product');
    const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, b.employee_id)
      .input('m', sql.Char(7), b.month).input('v', sql.Decimal(14, 2), b.value_target).input('n', sql.Int, b.new_outlets_target)
      .query(`
        MERGE order_book.targets WITH (HOLDLOCK) AS t
        USING (SELECT @cid AS company_id, @emp AS employee_id, @m AS month) AS s
          ON t.company_id = s.company_id AND t.employee_id = s.employee_id AND t.month = s.month
        WHEN MATCHED THEN UPDATE SET value_target = @v, new_outlets_target = @n
        WHEN NOT MATCHED THEN INSERT (company_id, employee_id, month, value_target, new_outlets_target) VALUES (@cid, @emp, @m, @v, @n)
        OUTPUT inserted.target_id;`);
    const targetId = r.recordset[0].target_id;
    await tx.request().input('t', sql.Int, targetId).query('DELETE FROM order_book.target_products WHERE target_id = @t');
    for (const p of b.products) {
      await tx.request().input('t', sql.Int, targetId).input('p', sql.Int, p.product_id).input('n', sql.Int, p.pieces_target)
        .query('INSERT INTO order_book.target_products (target_id, product_id, pieces_target) VALUES (@t, @p, @n)');
    }
    return targetId;
  });
  await audit(user, 'target.save', { entityId: id, label: b.month, newValues: { employee_id: b.employee_id, value_target: b.value_target } });
  return id;
}

async function remove(user, id) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query('DELETE FROM order_book.targets OUTPUT deleted.month WHERE target_id = @id AND company_id = @cid');
  if (!r.recordset.length) throw notFound('Target not found');
  await audit(user, 'target.delete', { entityId: id, label: r.recordset[0].month });
}

module.exports = { list, mine, save, remove, bounds };
