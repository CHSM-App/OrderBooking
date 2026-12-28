// A shop's account (FEATURE_PLAN.md Phase 4), in one place: the balance is
// never stored. It is opening balance + active invoices - active receipts -
// adjusted credit notes (a refunded credit note gave the money back).
// With invoicing off there are no invoices: a delivered order is what the
// shop owes (migration 035), so credit works for every company.
const { sql, getPool } = require('../db');
const { notFound } = require('../lib/errors');
const { toPaise, toRupees } = require('../lib/money');
const { nowIst } = require('../lib/dates');
const { age } = require('../lib/ageing');
const { settle } = require('../lib/settle');
const { assertOutletType } = require('./scope');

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
    AND (@shop IS NULL OR shop_id = @shop)
  UNION ALL
  SELECT o.shop_id, 'order', o.order_id, CONCAT(N'Order ', o.order_id), CAST(COALESCE(o.delivered_on, o.order_date) AS DATE),
         o.total_price, 0, DATEADD(minute, -330, o.created_at) -- India time; the others are UTC
  FROM order_book.orders o JOIN order_book.company c ON c.company_id = o.company_id
  WHERE o.company_id = @cid AND c.invoicing_enabled = 0 AND o.is_delivered = 1 AND o.cancelled_at IS NULL
    AND o.invoice_id IS NULL AND (@shop IS NULL OR o.shop_id = @shop)`;

// The balance of one shop in paise (requester: a pool or a transaction).
async function balanceOf(requester, companyId, shopId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('shop', sql.Int, shopId)
    .query(`SELECT ISNULL((SELECT opening_balance FROM dbo.shop_details WHERE shop_id = @shop AND company_id = @cid), 0)
                 + ISNULL((SELECT SUM(debit - credit) FROM (${ENTRIES_SQL}) e), 0) AS balance`);
  return toPaise(r.recordset[0].balance);
}

// GET /api/shops/:id/ledger: { shop, opening, rows (running balance), closing,
// balance (today), credit_limit }. Without from, from the first entry.
// One round trip, one pass: balance (today) is every entry; closing stops at `to`.
async function statement(user, shopId, { from, to }) {
  const pool = await getPool();
  const r = await pool.request().input('shop', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
    .query(`SELECT shop_id, shop_name, owner_name, address, mobile_no, gstin, opening_balance, opening_balance_date,
                   credit_limit, type
            FROM dbo.shop_details WHERE shop_id = @shop AND company_id = @cid;
            ${ENTRIES_SQL} ORDER BY doc_date, created_at OPTION (RECOMPILE);`);
  const [[found], entries] = r.recordsets;
  if (!found) throw notFound('Shop not found');
  const { type, ...shop } = found;
  if (type != null) assertOutletType(user, type);

  let running = toPaise(shop.opening_balance);
  let balance = running;
  const rows = [];
  for (const e of entries) {
    const amount = toPaise(e.debit) - toPaise(e.credit);
    balance += amount;
    const date = iso(e.doc_date);
    if (to && date > to) continue;
    running += amount;
    if (from && date < from) continue;
    rows.push({ kind: e.kind, id: e.id, no: e.no, date, debit: e.debit, credit: e.credit, balance: toRupees(running) });
  }
  const closing = running;
  const opening = rows.length ? closing - rows.reduce((s, r) => s + toPaise(r.debit) - toPaise(r.credit), 0) : closing;
  return {
    shop: { ...shop, opening_balance_date: iso(shop.opening_balance_date) },
    from: from ?? null, to: to ?? null,
    opening: toRupees(opening), rows, closing: toRupees(closing),
    balance: toRupees(balance),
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
  // One row per shop and day, not per document: ageing only looks at dates
  // (same-day debits paid oldest first age the same as their sum). Debits are
  // invoices and orders, credits receipts and credit notes.
  const days = (await req().query(`SELECT shop_id, doc_date, SUM(debit) AS debit, SUM(credit) AS credit
    FROM (${ENTRIES_SQL}) e GROUP BY shop_id, doc_date OPTION (RECOMPILE)`)).recordset;

  const byShop = new Map(shops.map(s => [s.shop_id, { debits: [], credit: 0 }]));
  for (const s of shops) {
    // An opening balance owed is the oldest debit (undated: older than everything); a negative one, an advance.
    const opening = toPaise(s.opening_balance);
    if (opening > 0) byShop.get(s.shop_id).debits.push({ date: iso(s.opening_balance_date) ?? '2000-01-01', amount: opening });
    else byShop.get(s.shop_id).credit -= opening;
  }
  for (const d of days) {
    const acc = byShop.get(d.shop_id);
    if (!acc) continue;
    if (toPaise(d.debit) > 0) acc.debits.push({ date: iso(d.doc_date), amount: toPaise(d.debit) });
    acc.credit += toPaise(d.credit);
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

// What a receipt settled, for its print and page (computed on read): the
// shop's entries before it (by date, then entry time) through lib/settle.js.
// receipt: { receipt_id, shop_id, total }. Rupees: { previous_balance,
// balance_after, settled: [{ no, date, bill, paid, due }] }.
async function settlement(requester, companyId, receipt) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('shop', sql.Int, receipt.shop_id)
    .input('id', sql.Int, receipt.receipt_id)
    .query(`DECLARE @date DATE, @at DATETIME2;
            SELECT @date = receipt_date, @at = created_at FROM order_book.shop_receipts WHERE receipt_id = @id AND company_id = @cid;
            SELECT opening_balance, opening_balance_date FROM dbo.shop_details WHERE shop_id = @shop AND company_id = @cid;
            SELECT no, doc_date, debit, credit FROM (${ENTRIES_SQL}) e
            WHERE doc_date < @date OR (doc_date = @date AND created_at < @at)
            ORDER BY doc_date, created_at OPTION (RECOMPILE);`);
  const [[shop], rows] = r.recordsets;
  // The opening balance is the oldest entry: owed (a debit) or an advance (a credit).
  const opening = toPaise(shop?.opening_balance ?? 0);
  const entries = [
    ...(opening ? [{ no: 'Opening balance', date: iso(shop.opening_balance_date),
      debit: Math.max(opening, 0), credit: Math.max(-opening, 0) }] : []),
    ...rows.map(e => ({ no: e.no, date: iso(e.doc_date), debit: toPaise(e.debit), credit: toPaise(e.credit) })),
  ];
  const s = settle(entries, toPaise(receipt.total));
  return {
    previous_balance: toRupees(s.previous), balance_after: toRupees(s.after),
    settled: s.rows.map(x => ({ ...x, bill: toRupees(x.bill), paid: toRupees(x.paid), due: toRupees(x.due) })),
  };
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

module.exports = { balanceOf, statement, outstanding, settlement, orderWarnings };
