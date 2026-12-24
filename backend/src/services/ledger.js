// A shop's account (FEATURE_PLAN.md Phase 4), in one place: the balance is
// never stored. It is opening balance + active invoices - active receipts -
// adjusted credit notes (a refunded credit note gave the money back).
const { sql, getPool } = require('../db');
const { notFound } = require('../lib/errors');
const { toPaise, toRupees } = require('../lib/money');
const { nowIst } = require('../lib/dates');
const { age } = require('../lib/ageing');
const { assertShopFor } = require('./scope');

const todayIst = () => nowIst().toISOString().slice(0, 10);
const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d ? String(d).slice(0, 10) : null);

// Every entry of a company's shops' accounts (shop filter optional).
const ENTRIES_SQL = `
  SELECT shop_id, 'invoice' AS kind, invoice_id AS id, invoice_no AS no, invoice_date AS doc_date, total AS debit, 0 AS credit, created_at
  FROM order_book.invoices WHERE company_id = @cid AND status = 'active' AND (@shop IS NULL OR shop_id = @shop)
  UNION ALL
  SELECT shop_id, 'receipt', receipt_id, receipt_no, receipt_date, 0, total, created_at
  FROM order_book.shop_receipts WHERE company_id = @cid AND status = 'active' AND (@shop IS NULL OR shop_id = @shop)
  UNION ALL
  SELECT shop_id, 'credit_note', cn_id, cn_no, cn_date, 0, total, created_at
  FROM order_book.credit_notes WHERE company_id = @cid AND status = 'active' AND settle_mode = 'adjust'
    AND (@shop IS NULL OR shop_id = @shop)`;

// The balance of one shop in paise (requester: a pool or a transaction).
async function balanceOf(requester, companyId, shopId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('shop', sql.Int, shopId)
    .query(`SELECT ISNULL((SELECT opening_balance FROM dbo.shop_details WHERE shop_id = @shop AND company_id = @cid), 0)
                 + ISNULL((SELECT SUM(debit - credit) FROM (${ENTRIES_SQL}) e), 0) AS balance`);
  return toPaise(r.recordset[0].balance);
}

// GET /api/shops/:id/ledger: { shop, opening, rows (running balance), closing,
// balance (today), credit_limit }. Without from, from the first entry.
async function statement(user, shopId, { from, to }) {
  const pool = await getPool();
  await assertShopFor(pool, user, shopId);
  const shop = (await pool.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
    .query(`SELECT shop_id, shop_name, owner_name, address, mobile_no, gstin, opening_balance, opening_balance_date, credit_limit
            FROM dbo.shop_details WHERE shop_id = @id AND company_id = @cid`)).recordset[0];
  if (!shop) throw notFound('Shop not found');
  const entries = (await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('shop', sql.Int, shopId)
    .query(`${ENTRIES_SQL} ORDER BY doc_date, created_at`)).recordset;

  let running = toPaise(shop.opening_balance);
  const rows = [];
  for (const e of entries) {
    const date = iso(e.doc_date);
    if (to && date > to) break;
    running += toPaise(e.debit) - toPaise(e.credit);
    if (from && date < from) continue;
    rows.push({ kind: e.kind, id: e.id, no: e.no, date, debit: e.debit, credit: e.credit, balance: toRupees(running) });
  }
  const closing = running;
  const opening = rows.length ? closing - rows.reduce((s, r) => s + toPaise(r.debit) - toPaise(r.credit), 0) : closing;
  return {
    shop: { ...shop, opening_balance_date: iso(shop.opening_balance_date) },
    from: from ?? null, to: to ?? null,
    opening: toRupees(opening), rows, closing: toRupees(closing),
    balance: toRupees(await balanceOf(pool, user.company_id, shopId)),
  };
}

// GET /api/outstanding (admin): every shop with a balance, ageing buckets,
// oldest due first. employee_id: the shops of that SO's region.
async function outstanding(user, { region_id, employee_id }) {
  const pool = await getPool();
  const req = () => pool.request().input('cid', sql.NVarChar(30), user.company_id).input('shop', sql.Int, null);
  const shops = (await req().input('region', sql.Int, region_id ?? null).input('emp', sql.Int, employee_id ?? null).query(`
    SELECT s.shop_id, s.shop_name, s.mobile_no, s.region_id, r.region_name, s.opening_balance, s.opening_balance_date,
           s.credit_limit
    FROM dbo.shop_details s LEFT JOIN dbo.region r ON r.region_id = s.region_id
    WHERE s.company_id = @cid AND s.active_status = 0
      AND (@region IS NULL OR s.region_id = @region)
      AND (@emp IS NULL OR s.region_id = (SELECT region_id FROM dbo.employee_login WHERE emp_id = @emp AND company_id = @cid))`)).recordset;
  const entries = (await req().query(ENTRIES_SQL)).recordset;

  const byShop = new Map(shops.map(s => [s.shop_id, { debits: [], credit: 0 }]));
  for (const s of shops) {
    // An opening balance owed is the oldest debit (undated: older than everything); a negative one, an advance.
    const opening = toPaise(s.opening_balance);
    if (opening > 0) byShop.get(s.shop_id).debits.push({ date: iso(s.opening_balance_date) ?? '2000-01-01', amount: opening });
    else byShop.get(s.shop_id).credit -= opening;
  }
  for (const e of entries) {
    const acc = byShop.get(e.shop_id);
    if (!acc) continue;
    if (e.kind === 'invoice') acc.debits.push({ date: iso(e.doc_date), amount: toPaise(e.debit) });
    else acc.credit += toPaise(e.credit);
  }
  const today = todayIst();
  return shops
    .map(s => {
      const { debits, credit } = byShop.get(s.shop_id);
      const a = age(debits, credit, today);
      return {
        shop_id: s.shop_id, shop_name: s.shop_name, mobile_no: s.mobile_no, region_id: s.region_id, region_name: s.region_name,
        credit_limit: s.credit_limit, balance: toRupees(a.balance), oldest_due: a.oldest_due,
        buckets: a.buckets.map(toRupees),
      };
    })
    .filter(s => s.balance !== 0)
    .sort((x, y) => (x.oldest_due ?? '9999').localeCompare(y.oldest_due ?? '9999') || y.balance - x.balance);
}

// POST /api/orders: ['CREDIT_LIMIT'] when the shop's balance plus this order
// is over its credit limit. A warning only; it never blocks (Phase 9 approvals).
async function orderWarnings(companyId, orderId) {
  const pool = await getPool();
  const o = (await pool.request().input('id', sql.Int, orderId).input('cid', sql.NVarChar(30), companyId).query(`
    SELECT o.shop_id, o.total_price, s.credit_limit FROM order_book.orders o
    JOIN dbo.shop_details s ON s.shop_id = o.shop_id WHERE o.order_id = @id AND o.company_id = @cid`)).recordset[0];
  if (!o || o.credit_limit == null) return [];
  const balance = await balanceOf(pool, companyId, o.shop_id);
  return balance + toPaise(o.total_price) > toPaise(o.credit_limit) ? ['CREDIT_LIMIT'] : [];
}

module.exports = { balanceOf, statement, outstanding, orderWarnings };
