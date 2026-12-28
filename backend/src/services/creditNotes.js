// Goods returned against an invoice (migration 022; FEATURE_PLAN.md Phase 4).
// - Each returned line is that share of the invoice line, at the invoice's
//   own rates and discount; the last return of a line takes what is left, so
//   the paise always add back to the invoice line.
// - At most what was invoiced minus what was already returned.
// - The admin always may; an SO (or an admin in Field work) only while van
//   sales are on, numbering from their phone's C<emp> series.
// - 'adjust' lowers the shop's balance; 'refund' handed the money back.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict, forbidden } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { toPaise, toRupees } = require('../lib/money');
const { splitTax } = require('../lib/gst');
const numbering = require('../lib/numbering');
const { assertShopFor } = require('./scope');
const { receiptToken, companyFor, nextOfficeSeq, isDuplicate, todayIst, units } = require('./invoices');
const stock = require('./stock');
const vanStock = require('./vanStock');

async function findByClientId(requester, companyId, clientId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('c', sql.NVarChar(64), clientId)
    .query('SELECT cn_id FROM order_book.credit_notes WHERE company_id = @cid AND client_cn_id = @c');
  return r.recordset[0]?.cn_id ?? null;
}

// The returned share of an invoice line (paise): proportional, and the last
// return takes the remainder. line: the invoice item with returned_units,
// returned_taxable, returned_tax (active credit notes so far).
function returnedShare(line, retUnits) {
  const all = units(line.quantity, line.loose_qty, line.qty_per_box);
  const taxable = toPaise(line.taxable_amount);
  const tax = toPaise(line.tax_amount);
  if (line.returned_units + retUnits === all) {
    return { taxable: taxable - toPaise(line.returned_taxable), tax: tax - toPaise(line.returned_tax) };
  }
  return { taxable: Math.round((taxable * retUnits) / all), tax: Math.round((tax * retUnits) / all) };
}

// b: { client_cn_id?, cn_no?, cn_date?, invoice_id, reason, settle_mode,
// refund_mode?, lines: [{ invoice_item_id, quantity, loose_qty, restock }],
// notes?, device_id? }. Returns { cnId, created }.
// office: the office series and no outlet-type check, for a credit note the
// system raises (a short delivery, services/dispatch.js) even when a field
// user records it.
async function create(user, b, { office = false } = {}) {
  const pool = await getPool();
  if (b.client_cn_id) {
    const existing = await findByClientId(pool, user.company_id, b.client_cn_id);
    if (existing) return { cnId: existing, created: false };
  }
  const field = user.kind === 'employee' && !office;
  const date = b.cn_date ?? todayIst();
  const own = field ? numbering.ownDeviceNo(b.cn_no, 'credit_note', user.id, date) : null;
  if (field && !own) {
    throw badRequest('The credit note number does not match your phone series and its date.', 'CN_NO_INVALID');
  }

  let result;
  try {
    result = await withTransaction(async tx => {
      const co = await companyFor(tx, user.company_id, true);
      if (field && !co.van_sales_enabled) throw forbidden('Returns at the shop need van sales on.', 'VAN_SALES_OFF');
      const inv = (await tx.request().input('id', sql.Int, b.invoice_id).input('cid', sql.NVarChar(30), user.company_id)
        .query(`SELECT invoice_id, order_id, shop_id, employee_id, status, is_interstate FROM order_book.invoices
                WHERE invoice_id = @id AND company_id = @cid`)).recordset[0];
      if (!inv) throw notFound('Invoice not found');
      if (inv.status !== 'active') throw conflict('This invoice is cancelled.', 'INVOICE_CANCELLED');
      if (!office) await assertShopFor(tx, user, inv.shop_id);

      // The invoice's lines with what active credit notes already returned (locked against a parallel return).
      const items = new Map((await tx.request().input('id', sql.Int, inv.invoice_id).query(`
        SELECT ii.invoice_item_id, ii.order_item_id, ii.sub_item_id, ii.product_name, ii.quantity, ii.loose_qty, ii.qty_per_box, ii.tax_rate,
               ii.taxable_amount, ii.tax_amount,
               ISNULL(SUM(CASE WHEN ii.qty_per_box > 0 THEN ci.quantity * ii.qty_per_box + ci.loose_qty ELSE ci.quantity END), 0) AS returned_units,
               ISNULL(SUM(ci.taxable_amount), 0) AS returned_taxable, ISNULL(SUM(ci.tax_amount), 0) AS returned_tax
        FROM order_book.invoice_items ii WITH (UPDLOCK)
        LEFT JOIN order_book.credit_note_items ci ON ci.invoice_item_id = ii.invoice_item_id
          AND EXISTS (SELECT 1 FROM order_book.credit_notes c WHERE c.cn_id = ci.cn_id AND c.status = 'active')
        WHERE ii.invoice_id = @id
        GROUP BY ii.invoice_item_id, ii.order_item_id, ii.sub_item_id, ii.product_name, ii.quantity, ii.loose_qty, ii.qty_per_box, ii.tax_rate,
                 ii.taxable_amount, ii.tax_amount`)).recordset.map(i => [i.invoice_item_id, i]));

      const lines = [];
      for (const l of b.lines) {
        const it = items.get(l.invoice_item_id);
        if (!it) throw badRequest('A returned line is not on this invoice');
        if (l.loose_qty && (!it.qty_per_box || l.loose_qty >= it.qty_per_box)) {
          throw badRequest(`${it.product_name}: pieces must be fewer than a box`);
        }
        const ret = units(l.quantity, l.loose_qty, it.qty_per_box);
        if (ret === 0) continue;
        const left = units(it.quantity, it.loose_qty, it.qty_per_box) - it.returned_units;
        if (ret > left) throw badRequest(`${it.product_name}: only ${left} left to return`, 'RETURN_TOO_MANY');
        lines.push({ ...l, it, units: ret, ...returnedShare(it, ret) });
      }
      if (!lines.length) throw badRequest('A credit note needs at least one line');

      const split = splitTax(lines.map(l => ({ tax_rate: l.it.tax_rate, tax: l.tax })), inv.is_interstate);
      const taxable = lines.reduce((s, l) => s + l.taxable, 0);
      const total = taxable + split.cgst + split.sgst + split.igst;
      let no = own;
      let cnNo = b.cn_no;
      if (!field) {
        const fy = numbering.fyOf(date);
        const seq = await nextOfficeSeq(tx, user.company_id, 'order_book.credit_notes', fy);
        no = { series: numbering.OFFICE, fy, seq };
        cnNo = numbering.format(numbering.KINDS.credit_note.office, fy, seq);
      }
      const r = await tx.request()
        .input('cid', sql.NVarChar(30), user.company_id).input('no', sql.NVarChar(16), cnNo)
        .input('series', sql.NVarChar(10), no.series).input('fy', sql.SmallInt, no.fy).input('seq', sql.Int, no.seq)
        .input('date', sql.Date, date).input('inv', sql.Int, inv.invoice_id).input('shop', sql.Int, inv.shop_id)
        .input('emp', sql.Int, field ? user.id : inv.employee_id).input('kind', sql.NVarChar(10), user.kind)
        .input('by', sql.Int, user.id).input('reason', sql.NVarChar(10), b.reason)
        .input('settle', sql.NVarChar(10), b.settle_mode).input('refund', sql.NVarChar(10), b.refund_mode ?? null)
        .input('taxable', sql.Decimal(12, 2), toRupees(taxable))
        .input('cgst', sql.Decimal(12, 2), toRupees(split.cgst)).input('sgst', sql.Decimal(12, 2), toRupees(split.sgst))
        .input('igst', sql.Decimal(12, 2), toRupees(split.igst)).input('total', sql.Decimal(12, 2), toRupees(total))
        .input('client', sql.NVarChar(64), b.client_cn_id ?? null).input('device', sql.NVarChar(64), b.device_id ?? null)
        .input('notes', sql.NVarChar(500), b.notes ?? null).input('token', sql.Char(16), receiptToken())
        .query(`INSERT INTO order_book.credit_notes (company_id, cn_no, series, fy, seq, cn_date, invoice_id, shop_id,
                  employee_id, created_by_kind, created_by_id, reason, settle_mode, refund_mode, taxable_amount, cgst, sgst,
                  igst, total, client_cn_id, device_id, notes, receipt_token)
                OUTPUT inserted.cn_id
                VALUES (@cid, @no, @series, @fy, @seq, @date, @inv, @shop, @emp, @kind, @by, @reason, @settle, @refund,
                  @taxable, @cgst, @sgst, @igst, @total, @client, @device, @notes, @token)`);
      const cnId = r.recordset[0].cn_id;
      for (const l of lines) {
        await tx.request().input('cn', sql.Int, cnId).input('ii', sql.Int, l.invoice_item_id)
          .input('qty', sql.Int, l.quantity).input('loose', sql.Int, l.loose_qty || 0)
          .input('taxable', sql.Decimal(12, 2), toRupees(l.taxable)).input('tax', sql.Decimal(12, 2), toRupees(l.tax))
          .input('total', sql.Decimal(12, 2), toRupees(l.taxable + l.tax)).input('restock', sql.Bit, !!l.restock)
          .query(`INSERT INTO order_book.credit_note_items (cn_id, invoice_item_id, quantity, loose_qty, taxable_amount,
                    tax_amount, total_price, restock)
                  VALUES (@cn, @ii, @qty, @loose, @taxable, @tax, @total, @restock)`);
        // Good goods go back on the shelf (Phase 5); damaged or expired ones don't.
        if (l.restock) {
          await stock.returnToStock(tx, user, cnId, {
            invoice_id: inv.invoice_id, invoice_item_id: l.invoice_item_id, order_id: inv.order_id,
            order_item_id: l.it.order_item_id, sub_item_id: l.it.sub_item_id, units: l.units,
          });
        }
      }
      // Taken back at the shop: onto the field user's van (migration 039).
      if (field) {
        await vanStock.putBack(tx, user, cnId,
          lines.filter(l => l.restock).map(l => ({ sub_item_id: l.it.sub_item_id, units: l.units })), date);
      }
      return { cnId, cnNo, total };
    });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    const again = b.client_cn_id && await findByClientId(pool, user.company_id, b.client_cn_id);
    if (again) return { cnId: again, created: false };
    throw conflict(`Credit note number ${b.cn_no} is already used.`, 'CN_NO_TAKEN');
  }
  await audit(user, 'credit_note.create', {
    entityId: result.cnId, label: result.cnNo, newValues: { invoice_id: b.invoice_id, total: toRupees(result.total) },
  });
  return { cnId: result.cnId, created: true };
}

const LIST_SQL = `
  SELECT c.cn_id, c.company_id, c.cn_no, c.cn_date, c.invoice_id, i.invoice_no, i.invoice_date, i.is_interstate, i.gst_applied,
         c.shop_id, s.shop_name, s.address AS buyer_address, s.gstin AS buyer_gstin, c.employee_id, e.emp_name,
         c.reason, c.settle_mode, c.refund_mode, c.taxable_amount, c.cgst, c.sgst, c.igst, c.total, c.notes, c.status,
         c.cancel_reason, c.receipt_token, c.created_at
  FROM order_book.credit_notes c
  JOIN order_book.invoices i ON i.invoice_id = c.invoice_id
  LEFT JOIN dbo.shop_details s ON s.shop_id = c.shop_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = c.employee_id`;

// q: { shop_id, invoice_id, from, to, status }. Employees see their own.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .input('shop', sql.Int, q.shop_id ?? null).input('inv', sql.Int, q.invoice_id ?? null)
    .input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null).input('status', sql.NVarChar(10), q.status ?? null)
    .query(`SELECT TOP 1000 * FROM (${LIST_SQL}
              WHERE c.company_id = @cid AND (@emp IS NULL OR c.employee_id = @emp) AND (@shop IS NULL OR c.shop_id = @shop)
                AND (@inv IS NULL OR c.invoice_id = @inv) AND (@from IS NULL OR c.cn_date >= @from)
                AND (@to IS NULL OR c.cn_date <= @to) AND (@status IS NULL OR c.status = @status)) x
            ORDER BY cn_date DESC, cn_id DESC
            OPTION (RECOMPILE)`); // a plan per filter set (see invoices.list)
  return r.recordset;
}

const ITEMS_SQL = `
  SELECT ci.cn_item_id, ci.invoice_item_id, ii.product_name, ii.measuring_unit, ii.available_unit, ii.qty_per_box,
         ii.price, ii.tax_rate, ii.hsn_code, ci.quantity, ci.loose_qty, ci.taxable_amount, ci.tax_amount, ci.total_price, ci.restock
  FROM order_book.credit_note_items ci JOIN order_book.invoice_items ii ON ii.invoice_item_id = ci.invoice_item_id
  WHERE ci.cn_id = @id ORDER BY ci.cn_item_id`;

async function get(user, cnId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, cnId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .query(`${LIST_SQL} WHERE c.cn_id = @id AND c.company_id = @cid AND (@emp IS NULL OR c.employee_id = @emp)`);
  if (!r.recordset[0]) throw notFound('Credit note not found');
  const items = await pool.request().input('id', sql.Int, cnId).query(ITEMS_SQL);
  return { ...r.recordset[0], items: items.recordset };
}

// Admin. The goods count as not returned again (restocked ones leave stock
// again); the number stays used.
async function cancel(user, cnId, reason) {
  await withTransaction(async tx => {
    const r = await tx.request().input('id', sql.Int, cnId).input('cid', sql.NVarChar(30), user.company_id)
      .input('reason', sql.NVarChar(200), reason)
      .query(`UPDATE order_book.credit_notes SET status = 'cancelled', cancelled_at = SYSUTCDATETIME(), cancel_reason = @reason
              WHERE cn_id = @id AND company_id = @cid AND status = 'active'`);
    if (r.rowsAffected[0] !== 1) throw notFound('Credit note not found or already cancelled');
    await stock.reverse(tx, user, 'credit_note', cnId);
    await vanStock.reverse(tx, user, 'credit_note', cnId);
  });
  await audit(user, 'credit_note.cancel', { entityId: cnId, newValues: { reason } });
}

// The public page's data (GET /cn/:token).
async function byToken(token) {
  const pool = await getPool();
  const r = await pool.request().input('t', sql.Char(16), token).query(`${LIST_SQL} WHERE c.receipt_token = @t`);
  if (!r.recordset[0]) return null;
  const items = await pool.request().input('id', sql.Int, r.recordset[0].cn_id).query(ITEMS_SQL);
  return { ...r.recordset[0], items: items.recordset };
}

module.exports = { create, list, get, cancel, byToken, returnedShare };
