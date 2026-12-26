// Reports (FEATURE_PLAN.md Phase 6), admin. Sales come from invoices while
// invoicing is on, else from orders (not cancelled), so a company without
// invoicing still sees its numbers.
const { sql, getPool } = require('../db');
const { badRequest } = require('../lib/errors');
const { nowIst } = require('../lib/dates');

const todayIst = () => nowIst().toISOString().slice(0, 10);

// How each grouping labels and keys a sales line (aliases from the queries below).
const GROUPS = {
  day: { key: 'CONVERT(char(10), d.doc_date, 23)', label: 'CONVERT(char(10), d.doc_date, 23)' },
  month: { key: "FORMAT(d.doc_date, 'yyyy-MM')", label: "FORMAT(d.doc_date, 'yyyy-MM')" },
  region: { key: 's.region_id', label: 'r.region_name' },
  employee: { key: 'd.employee_id', label: 'e.emp_name' },
  shop: { key: 'd.shop_id', label: 's.shop_name' },
  product: { key: 'd.product_id', label: 'MAX(d.product_name)', lines: true },
};

// One row per document (or per line, for products): doc_date, shop_id,
// employee_id, taxable, tax, total. Invoices when invoicing is on.
function source(invoicing, lines) {
  if (invoicing) {
    return lines
      ? `SELECT i.invoice_date AS doc_date, i.shop_id, i.employee_id, ii.product_id, ii.product_name,
                CASE WHEN ii.qty_per_box > 0 THEN ii.quantity * ii.qty_per_box + ii.loose_qty ELSE ii.quantity END AS pieces,
                ii.taxable_amount AS taxable, ii.tax_amount AS tax, ii.total_price AS total, ii.unit_cost
         FROM order_book.invoices i JOIN order_book.invoice_items ii ON ii.invoice_id = i.invoice_id
         WHERE i.company_id = @cid AND i.status = 'active' AND i.invoice_date BETWEEN @from AND @to`
      : `SELECT i.invoice_date AS doc_date, i.shop_id, i.employee_id, i.taxable_amount AS taxable,
                i.cgst + i.sgst + i.igst AS tax, i.total
         FROM order_book.invoices i
         WHERE i.company_id = @cid AND i.status = 'active' AND i.invoice_date BETWEEN @from AND @to`;
  }
  return lines
    ? `SELECT CAST(o.order_date AS DATE) AS doc_date, o.shop_id, o.employee_id, oi.product_id, oi.product_name,
              CASE WHEN oi.qty_per_box > 0 THEN oi.quantity * oi.qty_per_box + oi.loose_qty ELSE oi.quantity END AS pieces,
              ISNULL(oi.taxable_amount, oi.total_price) AS taxable, ISNULL(oi.tax_amount, 0) AS tax, oi.total_price AS total,
              CAST(NULL AS DECIMAL(12,4)) AS unit_cost
       FROM order_book.orders o JOIN order_book.order_items oi ON oi.order_id = o.order_id
       WHERE o.company_id = @cid AND o.cancelled_at IS NULL AND CAST(o.order_date AS DATE) BETWEEN @from AND @to`
    : `SELECT CAST(o.order_date AS DATE) AS doc_date, o.shop_id, o.employee_id,
              ISNULL(o.total_price - o.tax_amount, o.total_price) AS taxable, ISNULL(o.tax_amount, 0) AS tax, o.total_price AS total
       FROM order_book.orders o
       WHERE o.company_id = @cid AND o.cancelled_at IS NULL AND CAST(o.order_date AS DATE) BETWEEN @from AND @to`;
}

async function invoicingOn(pool, companyId) {
  return !!(await pool.request().input('cid', sql.NVarChar(30), companyId)
    .query('SELECT invoicing_enabled FROM order_book.company WHERE company_id = @cid')).recordset[0]?.invoicing_enabled;
}

const req = (pool, user, from, to) => pool.request().input('cid', sql.NVarChar(30), user.company_id)
  .input('from', sql.Date, from).input('to', sql.Date, to);

/**
 * GET /api/reports/sales: { from, to, by, source, rows: [{ key, label, docs,
 * taxable, tax, total }], totals }. by: day | month | region | employee |
 * shop | product (product rows count pieces instead of documents).
 */
async function sales(user, { from, to, by }) {
  const g = GROUPS[by];
  if (!g) throw badRequest('by must be day, month, region, employee, shop or product');
  const pool = await getPool();
  const invoicing = await invoicingOn(pool, user.company_id);
  const lines = !!g.lines;
  const r = await req(pool, user, from, to).query(`
    SELECT ${g.key} AS [key], ${g.label} AS label, ${lines ? 'SUM(d.pieces)' : 'COUNT(*)'} AS docs,
           SUM(d.taxable) AS taxable, SUM(d.tax) AS tax, SUM(d.total) AS total
    FROM (${source(invoicing, lines)}) d
    LEFT JOIN dbo.shop_details s ON s.shop_id = d.shop_id
    LEFT JOIN dbo.region r ON r.region_id = s.region_id
    LEFT JOIN dbo.employee_login e ON e.emp_id = d.employee_id
    GROUP BY ${g.key}${g.label.startsWith('MAX(') || g.label === g.key ? '' : `, ${g.label}`}
    ORDER BY ${by === 'day' || by === 'month' ? '[key]' : 'SUM(d.total) DESC'}`);
  const rows = r.recordset.map(x => ({
    key: x.key, label: x.label ?? String(x.key ?? '—'), docs: Number(x.docs),
    taxable: Number(x.taxable), tax: Number(x.tax), total: Number(x.total),
  }));
  const sum = k => Math.round(rows.reduce((s, x) => s + x[k], 0) * 100) / 100;
  return { from, to, by, source: invoicing ? 'invoices' : 'orders', rows, totals: { docs: sum('docs'), taxable: sum('taxable'), tax: sum('tax'), total: sum('total') } };
}

// GET /api/reports/collections: receipts by SO and mode (office receipts as "Office").
async function collections(user, { from, to }) {
  const pool = await getPool();
  const r = await req(pool, user, from, to).query(`
    SELECT r.employee_id, ISNULL(e.emp_name, 'Office') AS emp_name, t.mode, COUNT(DISTINCT r.receipt_id) AS receipts, SUM(t.amount) AS amount
    FROM order_book.shop_receipts r JOIN order_book.shop_receipt_tenders t ON t.receipt_id = r.receipt_id
    LEFT JOIN dbo.employee_login e ON e.emp_id = r.employee_id
    WHERE r.company_id = @cid AND r.status = 'active' AND r.receipt_date BETWEEN @from AND @to
    GROUP BY r.employee_id, e.emp_name, t.mode ORDER BY e.emp_name, t.mode`);
  return { from, to, rows: r.recordset.map(x => ({ ...x, amount: Number(x.amount) })) };
}

// GET /api/reports/profit: per product, sales (ex-GST) against the cost frozen
// on each invoice line (Phase 5). Lines without a cost count in "cost missing".
async function profit(user, { from, to }) {
  const pool = await getPool();
  const r = await req(pool, user, from, to).query(`
    SELECT d.product_id, MAX(d.product_name) AS product_name, SUM(d.pieces) AS pieces, SUM(d.taxable) AS sales,
           SUM(CASE WHEN d.unit_cost IS NOT NULL THEN d.pieces * d.unit_cost ELSE 0 END) AS cost,
           SUM(CASE WHEN d.unit_cost IS NULL THEN d.taxable ELSE 0 END) AS sales_without_cost
    FROM (${source(true, true)}) d
    GROUP BY d.product_id ORDER BY SUM(d.taxable) DESC`);
  const rows = r.recordset.map(x => {
    const costed = Number(x.sales) - Number(x.sales_without_cost);
    const cost = Math.round(Number(x.cost) * 100) / 100;
    return {
      product_id: x.product_id, product_name: x.product_name, pieces: Number(x.pieces), sales: Number(x.sales),
      cost, profit: Math.round((costed - cost) * 100) / 100,
      margin_pct: costed > 0 ? Math.round(((costed - cost) / costed) * 1000) / 10 : null,
      cost_missing: Number(x.sales_without_cost),
    };
  });
  return { from, to, rows };
}

// GET /api/reports/dashboard: today at a glance for the admin home.
async function dashboard(user) {
  const pool = await getPool();
  const today = todayIst();
  const r = await req(pool, user, today, today).query(`
    SELECT
      (SELECT COUNT(*) FROM order_book.orders WHERE company_id = @cid AND cancelled_at IS NULL AND CAST(order_date AS DATE) = @from) AS orders,
      (SELECT ISNULL(SUM(total_price), 0) FROM order_book.orders WHERE company_id = @cid AND cancelled_at IS NULL AND CAST(order_date AS DATE) = @from) AS orders_value,
      (SELECT COUNT(*) FROM order_book.invoices WHERE company_id = @cid AND status = 'active' AND invoice_date = @from) AS invoices,
      (SELECT ISNULL(SUM(total), 0) FROM order_book.invoices WHERE company_id = @cid AND status = 'active' AND invoice_date = @from) AS invoices_value,
      (SELECT ISNULL(SUM(total), 0) FROM order_book.shop_receipts WHERE company_id = @cid AND status = 'active' AND receipt_date = @from) AS collected,
      (SELECT COUNT(*) FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
        WHERE p.company_id = @cid AND ISNULL(p.is_active, 1) = 1 AND ps.stock_qty IS NOT NULL
          AND ps.stock_qty <= ISNULL(ps.low_stock_threshold, 0)) AS low_stock,
      (SELECT COUNT(*) FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
        WHERE p.company_id = @cid AND ps.stock_qty < 0) AS negative_stock,
      (SELECT ISNULL(SUM(s.opening_balance), 0) FROM dbo.shop_details s WHERE s.company_id = @cid)
        + (SELECT ISNULL(SUM(total), 0) FROM order_book.invoices WHERE company_id = @cid AND status = 'active')
        - (SELECT ISNULL(SUM(total), 0) FROM order_book.shop_receipts WHERE company_id = @cid AND status = 'active')
        - (SELECT ISNULL(SUM(total), 0) FROM order_book.credit_notes WHERE company_id = @cid AND status = 'active' AND settle_mode = 'adjust')
        AS outstanding;
    -- The app's home cards (it pages the orders list, so it cannot add them up):
    -- today's orders by outlet type (1 SO's shops, 2 ASM's distributors), taken
    -- and delivered, and this month's delivered value.
    SELECT
      COUNT(CASE WHEN s.type = 1 THEN 1 END) AS so_taken,
      ISNULL(SUM(CASE WHEN s.type = 1 THEN o.total_price END), 0) AS so_taken_value,
      COUNT(CASE WHEN s.type = 1 AND o.is_delivered = 1 THEN 1 END) AS so_delivered,
      ISNULL(SUM(CASE WHEN s.type = 1 AND o.is_delivered = 1 THEN o.total_price END), 0) AS so_delivered_value,
      COUNT(CASE WHEN s.type = 2 THEN 1 END) AS asm_taken,
      ISNULL(SUM(CASE WHEN s.type = 2 THEN o.total_price END), 0) AS asm_taken_value,
      COUNT(CASE WHEN s.type = 2 AND o.is_delivered = 1 THEN 1 END) AS asm_delivered,
      ISNULL(SUM(CASE WHEN s.type = 2 AND o.is_delivered = 1 THEN o.total_price END), 0) AS asm_delivered_value,
      (SELECT ISNULL(SUM(total_price), 0) FROM order_book.orders WHERE company_id = @cid AND cancelled_at IS NULL
        AND is_delivered = 1 AND order_date >= DATEFROMPARTS(YEAR(@from), MONTH(@from), 1)) AS month_delivered_value
    FROM order_book.orders o LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
    WHERE o.company_id = @cid AND o.cancelled_at IS NULL AND CAST(o.order_date AS DATE) = @from`);
  const d = { ...r.recordsets[0][0], ...r.recordsets[1][0] };
  return Object.fromEntries(Object.entries(d).map(([k, v]) => [k, Number(v)]));
}

// GET /api/reports/distributors (Phase 9): shop sales grouped by the
// distributor that supplies each shop. An ASM sees the distributors of their
// region. rows: [{ distributor_id, distributor_name, shops, docs, total }];
// shops with no distributor are one row with distributor_id null.
async function distributors(user, { from, to }) {
  const pool = await getPool();
  const invoicing = await invoicingOn(pool, user.company_id);
  let region = null;
  if (user.kind === 'employee') {
    region = (await pool.request().input('id', sql.Int, user.id)
      .query('SELECT region_id FROM dbo.employee_login WHERE emp_id = @id')).recordset[0]?.region_id ?? -1;
  }
  const r = await req(pool, user, from, to).input('region', sql.Int, region).query(`
    SELECT s.distributor_id, MAX(ds.shop_name) AS distributor_name, COUNT(DISTINCT d.shop_id) AS shops,
           COUNT(*) AS docs, SUM(d.total) AS total
    FROM (${source(invoicing, false)}) d
    JOIN dbo.shop_details s ON s.shop_id = d.shop_id
    LEFT JOIN dbo.shop_details ds ON ds.shop_id = s.distributor_id
    WHERE ISNULL(s.type, 1) = 1 AND (@region IS NULL OR ISNULL(ds.region_id, s.region_id) = @region)
    GROUP BY s.distributor_id ORDER BY SUM(d.total) DESC`);
  return {
    from, to, source: invoicing ? 'invoices' : 'orders',
    rows: r.recordset.map(x => ({ ...x, docs: Number(x.docs), total: Number(x.total) })),
  };
}

module.exports = { sales, collections, profit, dashboard, distributors };
