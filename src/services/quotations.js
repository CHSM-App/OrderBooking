// Quotations (FEATURE_PLAN.md Phase 8; Billing Software routes/quotations.js).
// A quotation is an order kept for a shop, priced by the same rules as an
// order (lib/money.js; an SO who may not edit prices gets list prices). It is
// numbered QT/yy/nnnn, shared as a page (/q/:token), and converting it places
// the order (source 'quotation'). Converting prices it again under today's
// rules, so a changed price list shows up there, as on any order.
const config = require('../config');
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { toRupees } = require('../lib/money');
const numbering = require('../lib/numbering');
const { assertOwned, assertShopFor } = require('./scope');
const orders = require('./orders');
const { receiptToken, todayIst, isDuplicate } = require('./invoices');

const LABEL = 'QT';
const urlOf = token => `${config.publicBaseUrl}/q/${token}`;

// b: { shop_id, employee_id (admin), items, discount_pct, discount_amount, notes, valid_until,
// price_list_id }.
async function create(user, b) {
  const employeeId = user.kind === 'employee' ? user.id : b.employee_id;
  if (!employeeId) throw badRequest('employee_id is required');
  const date = todayIst();
  if (b.valid_until && b.valid_until < date) throw badRequest('valid_until cannot be in the past');
  const fy = numbering.fyOf(date);
  for (let attempt = 0; ; attempt++) {
    try {
      const q = await withTransaction(async tx => {
        if (user.kind === 'admin') await assertOwned(tx, 'employee', employeeId, user.company_id, 'employee');
        await assertShopFor(tx, user, b.shop_id);
        const { lines, cats, priced } = await orders.priceLines(tx, user, b.shop_id, b.items,
          await orders.catalogueFor(tx, user.company_id, b.items), b, { priceListId: b.price_list_id });
        const body = {
          // What was asked for: converting places it again, so today's list
          // prices and schemes (and the free lines they earn) apply then.
          items: b.items,
          discount_pct: b.discount_pct || 0,
          discount_amount: b.discount_amount || 0,
          notes: b.notes ?? null,
          price_list_id: b.price_list_id ?? null, // as picked (null: the shop's list when converting)
          // What the page and the app show; the order is priced again on converting.
          lines: lines.map((l, i) => ({
            product_name: cats[i].product_name, measuring_unit: cats[i].measuring_unit, available_unit: cats[i].available_unit,
            quantity: l.quantity, loose_qty: l.loose_qty || 0, qty_per_box: l.qty_per_box, price: l.price,
            tax_rate: l.tax_rate, taxable_amount: toRupees(priced.lines[i].taxable), tax_amount: toRupees(priced.lines[i].tax),
            total_price: toRupees(priced.lines[i].total),
          })),
        };
        const seq = (await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('fy', sql.SmallInt, fy).query(`
          SELECT ISNULL(MAX(seq), 0) + 1 AS n FROM order_book.quotations WITH (UPDLOCK, HOLDLOCK)
          WHERE company_id = @cid AND fy = @fy`)).recordset[0].n;
        const no = numbering.format(LABEL, fy, seq);
        const token = receiptToken();
        const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('no', sql.NVarChar(16), no)
          .input('fy', sql.SmallInt, fy).input('seq', sql.Int, seq).input('date', sql.Date, date)
          .input('valid', sql.Date, b.valid_until ?? null).input('shop', sql.Int, b.shop_id).input('emp', sql.Int, employeeId)
          .input('kind', sql.NVarChar(10), user.kind).input('by', sql.Int, user.id)
          .input('body', sql.NVarChar(sql.MAX), JSON.stringify(body))
          .input('sub', sql.Decimal(12, 2), toRupees(priced.subtotal)).input('disc', sql.Decimal(12, 2), toRupees(priced.discount))
          .input('tax', sql.Decimal(12, 2), toRupees(priced.tax)).input('total', sql.Decimal(12, 2), toRupees(priced.total))
          .input('token', sql.Char(16), token)
          .query(`INSERT INTO order_book.quotations (company_id, quotation_no, fy, seq, quotation_date, valid_until, shop_id,
                    employee_id, created_by_kind, created_by_id, body, subtotal, discount_amount, tax_amount, total, share_token)
                  OUTPUT inserted.quotation_id
                  VALUES (@cid, @no, @fy, @seq, @date, @valid, @shop, @emp, @kind, @by, @body, @sub, @disc, @tax, @total, @token)`);
        return { quotation_id: r.recordset[0].quotation_id, quotation_no: no, total: toRupees(priced.total), url: urlOf(token) };
      });
      await audit(user, 'quotation.create', { entityId: q.quotation_id, label: q.quotation_no });
      return q;
    } catch (err) {
      if (isDuplicate(err) && attempt < 2) continue; // two quotations took the same number; take the next
      throw err;
    }
  }
}

const LIST_SQL = `
  SELECT q.quotation_id, q.quotation_no, q.quotation_date, q.valid_until, q.shop_id, s.shop_name, s.address,
         q.employee_id, e.emp_name, q.body, q.subtotal, q.discount_amount, q.tax_amount, q.total, q.status,
         q.order_id, q.share_token, q.company_id, q.created_at
  FROM order_book.quotations q
  LEFT JOIN dbo.shop_details s ON s.shop_id = q.shop_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = q.employee_id`;

// The row as the app and page read it: the body's notes, price list (as
// picked) and lines, the link instead of its key.
function shape({ body, share_token: token, ...rest }) {
  const b = JSON.parse(body);
  return { ...rest, notes: b.notes, price_list_id: b.price_list_id ?? null, lines: b.lines, url: urlOf(token) };
}

// q: { status, shop_id }. Employees see the ones in their name.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .input('st', sql.NVarChar(10), q.status ?? null).input('shop', sql.Int, q.shop_id ?? null)
    .query(`SELECT TOP 500 * FROM (${LIST_SQL}) x WHERE company_id = @cid AND (@emp IS NULL OR employee_id = @emp)
              AND (@st IS NULL OR status = @st) AND (@shop IS NULL OR shop_id = @shop) ORDER BY quotation_id DESC`);
  return r.recordset.map(shape);
}

async function row(requester, user, id) {
  const r = await requester.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query(`${LIST_SQL} WHERE q.quotation_id = @id AND q.company_id = @cid`);
  const q = r.recordset[0];
  if (!q || (user.kind === 'employee' && q.employee_id !== user.id)) throw notFound('Quotation not found');
  return q;
}

const get = async (user, id) => shape(await row(await getPool(), user, id));

// Places the order. client_order_id 'qt-<id>' makes a retry return the same one.
async function convert(user, id) {
  const pool = await getPool();
  const q = await row(pool, user, id);
  if (q.status === 'converted') return { order_id: q.order_id, created: false };
  if (q.status !== 'open') throw conflict('This quotation was cancelled.', 'NOT_OPEN');
  const valid = q.valid_until && q.valid_until.toISOString().slice(0, 10);
  if (valid && valid < todayIst()) {
    throw conflict(`This quotation expired on ${valid}. Make a new one.`, 'QUOTATION_EXPIRED');
  }
  const b = JSON.parse(q.body);
  const { orderId, created } = await orders.create(user, {
    shop_id: q.shop_id, employee_id: q.employee_id, items: b.items, discount_pct: b.discount_pct,
    discount_amount: b.discount_amount, notes: b.notes, price_list_id: b.price_list_id, client_order_id: `qt-${id}`,
  }, { source: 'quotation' });
  await pool.request().input('id', sql.Int, id).input('o', sql.Int, orderId)
    .query(`UPDATE order_book.quotations SET status = 'converted', order_id = @o WHERE quotation_id = @id AND status = 'open'`);
  if (created) await audit(user, 'quotation.convert', { entityId: id, label: q.quotation_no, newValues: { order_id: orderId } });
  return { order_id: orderId, created };
}

async function cancel(user, id) {
  const pool = await getPool();
  const q = await row(pool, user, id);
  const r = await pool.request().input('id', sql.Int, id)
    .query(`UPDATE order_book.quotations SET status = 'cancelled' WHERE quotation_id = @id AND status = 'open'`);
  if (r.rowsAffected[0] !== 1) throw conflict(`This quotation is already ${q.status}.`, 'NOT_OPEN');
  await audit(user, 'quotation.cancel', { entityId: id, label: q.quotation_no });
}

// The public page's data (GET /q/:token).
async function byToken(token) {
  const pool = await getPool();
  const r = await pool.request().input('t', sql.Char(16), token).query(`${LIST_SQL} WHERE q.share_token = @t`);
  const q = r.recordset[0];
  return q ? shape(q) : null;
}

module.exports = { create, list, get, convert, cancel, byToken };
