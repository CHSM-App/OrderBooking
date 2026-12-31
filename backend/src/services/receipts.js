// Money collected from shops (migration 021; FEATURE_PLAN.md Phase 4).
// - The admin records a receipt numbered from the office series (RCPT/26/0001).
// - An SO (or an admin in Field work) collects at the shop, offline included,
//   numbering from their phone's R<emp> series; replays of client_receipt_id
//   return the receipt already saved.
// No advances: a receipt on account may not exceed the shop's balance (one
// for an order is capped by the app at what that order owes). A bounced
// cheque is a cancelled receipt; the number stays used.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { toPaise, toRupees } = require('../lib/money');
const numbering = require('../lib/numbering');
const { assertShopFor } = require('./scope');
const { receiptToken, nextOfficeSeq, isDuplicate, todayIst } = require('./invoices');
const { notify } = require('../lib/notify');
const ledger = require('./ledger');

async function findByClientId(requester, companyId, clientId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('c', sql.NVarChar(64), clientId)
    .query('SELECT receipt_id FROM order_book.shop_receipts WHERE company_id = @cid AND client_receipt_id = @c');
  return r.recordset[0]?.receipt_id ?? null;
}

// b: { client_receipt_id?, receipt_no?, receipt_date?, shop_id, tenders:
// [{ mode, amount, reference?, cheque_date? }], notes?, device_id?,
// client_order_id? (the order it was taken for: with the order or at delivery) }.
// Returns { receiptId, created }.
async function create(user, b) {
  const pool = await getPool();
  if (b.client_receipt_id) {
    const existing = await findByClientId(pool, user.company_id, b.client_receipt_id);
    if (existing) return { receiptId: existing, created: false };
  }
  const field = user.kind === 'employee';
  const date = b.receipt_date ?? todayIst();
  const own = field ? numbering.ownDeviceNo(b.receipt_no, 'receipt', user.id, date) : null;
  if (field && !own) {
    throw badRequest('The receipt number does not match your phone series and the receipt date.', 'RECEIPT_NO_INVALID');
  }
  const total = b.tenders.reduce((s, t) => s + toPaise(t.amount), 0);

  let receiptId;
  try {
    receiptId = await withTransaction(async tx => {
      await assertShopFor(tx, user, b.shop_id);
      // Taken for an order: once that order is on the server it must be this
      // shop's (an order still queued offline is linked when it arrives).
      if (b.client_order_id) {
        const o = (await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('co', sql.NVarChar(64), b.client_order_id)
          .query('SELECT shop_id FROM order_book.orders WHERE company_id = @cid AND client_order_id = @co')).recordset[0];
        if (o && o.shop_id !== b.shop_id) throw badRequest('That order is for another shop.', 'ORDER_OTHER_SHOP');
      } else {
        // No advances: a payment on account never exceeds what the shop owes.
        // The shop row lock keeps two payments from both passing. (One for an
        // order is capped by the app: the order may still be queued.)
        await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('shop', sql.Int, b.shop_id)
          .query('SELECT 1 FROM dbo.shop_details WITH (UPDLOCK, ROWLOCK) WHERE shop_id = @shop AND company_id = @cid');
        const owed = await ledger.balanceOf(tx, user.company_id, b.shop_id);
        if (total > owed) {
          throw badRequest(owed > 0 ? `The shop owes only Rs.${toRupees(owed).toFixed(2)}. Advance payments are not taken.`
            : 'The shop owes nothing. Advance payments are not taken.', 'RECEIPT_OVER_BALANCE');
        }
      }
      let no = own;
      let receiptNo = b.receipt_no;
      if (!field) {
        await tx.request().input('cid', sql.NVarChar(30), user.company_id)
          .query('SELECT 1 FROM order_book.company WITH (UPDLOCK, ROWLOCK) WHERE company_id = @cid');
        const fy = numbering.fyOf(date);
        const seq = await nextOfficeSeq(tx, user.company_id, 'order_book.shop_receipts', fy);
        no = { series: numbering.OFFICE, fy, seq };
        receiptNo = numbering.format(numbering.KINDS.receipt.office, fy, seq);
      }
      const r = await tx.request()
        .input('cid', sql.NVarChar(30), user.company_id).input('no', sql.NVarChar(16), receiptNo)
        .input('series', sql.NVarChar(10), no.series).input('fy', sql.SmallInt, no.fy).input('seq', sql.Int, no.seq)
        .input('date', sql.Date, date).input('shop', sql.Int, b.shop_id).input('emp', sql.Int, field ? user.id : null)
        .input('kind', sql.NVarChar(10), user.kind).input('by', sql.Int, user.id)
        .input('total', sql.Decimal(12, 2), toRupees(total))
        .input('client', sql.NVarChar(64), b.client_receipt_id ?? null).input('device', sql.NVarChar(64), b.device_id ?? null)
        .input('notes', sql.NVarChar(500), b.notes ?? null).input('token', sql.Char(16), receiptToken())
        .input('order', sql.NVarChar(64), b.client_order_id ?? null)
        .query(`INSERT INTO order_book.shop_receipts (company_id, receipt_no, series, fy, seq, receipt_date, shop_id,
                  employee_id, collected_by_kind, collected_by_id, total, client_receipt_id, device_id, notes, receipt_token,
                  client_order_id)
                OUTPUT inserted.receipt_id
                VALUES (@cid, @no, @series, @fy, @seq, @date, @shop, @emp, @kind, @by, @total, @client, @device, @notes, @token,
                  @order)`);
      const id = r.recordset[0].receipt_id;
      for (const t of b.tenders) {
        await tx.request().input('id', sql.Int, id).input('mode', sql.NVarChar(10), t.mode)
          .input('amount', sql.Decimal(12, 2), t.amount).input('ref', sql.NVarChar(40), t.reference ?? null)
          .input('cdate', sql.Date, t.cheque_date ?? null)
          .query(`INSERT INTO order_book.shop_receipt_tenders (receipt_id, mode, amount, reference, cheque_date)
                  VALUES (@id, @mode, @amount, @ref, @cdate)`);
      }
      return id;
    });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    const again = b.client_receipt_id && await findByClientId(pool, user.company_id, b.client_receipt_id);
    if (again) return { receiptId: again, created: false };
    throw conflict(`Receipt number ${b.receipt_no} is already used.`, 'RECEIPT_NO_TAKEN');
  }
  await audit(user, 'receipt.create', { entityId: receiptId, newValues: { shop_id: b.shop_id, total: toRupees(total) } });
  if (field) {
    await notify({ company_id: user.company_id, to: 'admin', type: 'receipt.new', ref_type: 'receipt', ref_id: receiptId,
      title: `Payment collected: Rs.${toRupees(total).toFixed(2)}`, body: b.receipt_no });
  }
  return { receiptId, created: true };
}

const LIST_SQL = `
  SELECT r.receipt_id, r.company_id, r.receipt_no, r.receipt_date, r.shop_id, s.shop_name,
         s.mobile_no AS shop_mobile, s.whatsapp_no AS shop_whatsapp, r.employee_id, e.emp_name, r.total,
         r.notes, r.status, r.cancel_reason, r.receipt_token, r.created_at,
         (SELECT t.mode, t.amount, t.reference, t.cheque_date FROM order_book.shop_receipt_tenders t
          WHERE t.receipt_id = r.receipt_id ORDER BY t.tender_id FOR JSON PATH) AS tenders
  FROM order_book.shop_receipts r
  LEFT JOIN dbo.shop_details s ON s.shop_id = r.shop_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = r.employee_id`;
const shape = r => ({ ...r, tenders: r.tenders ? JSON.parse(r.tenders) : [] });

// q: { shop_id, from, to, employee_id, status }. Employees see their own.
// ponytail: newest 1000, as invoices.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : q.employee_id ?? null)
    .input('shop', sql.Int, q.shop_id ?? null).input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .input('status', sql.NVarChar(10), q.status ?? null)
    .query(`SELECT TOP 1000 * FROM (${LIST_SQL}
              WHERE r.company_id = @cid AND (@emp IS NULL OR r.employee_id = @emp) AND (@shop IS NULL OR r.shop_id = @shop)
                AND (@from IS NULL OR r.receipt_date >= @from) AND (@to IS NULL OR r.receipt_date <= @to)
                AND (@status IS NULL OR r.status = @status)) x
            ORDER BY receipt_date DESC, receipt_id DESC
            OPTION (RECOMPILE)`); // a plan per filter set (see invoices.list)
  return r.recordset.map(shape);
}

async function get(user, receiptId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, receiptId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .query(`${LIST_SQL} WHERE r.receipt_id = @id AND r.company_id = @cid AND (@emp IS NULL OR r.employee_id = @emp)`);
  if (!r.recordset[0]) throw notFound('Receipt not found');
  return withSettlement(pool, r.recordset[0]);
}

// One receipt with the balance before and after it and the bills it settled
// (ledger.settlement); the list leaves these out.
const withSettlement = async (pool, row) => ({ ...shape(row), ...await ledger.settlement(pool, row.company_id, row) });

// Admin. reason 'bounced' for a cheque that came back.
async function cancel(user, receiptId, reason) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, receiptId).input('cid', sql.NVarChar(30), user.company_id)
    .input('reason', sql.NVarChar(200), reason)
    .query(`UPDATE order_book.shop_receipts SET status = 'cancelled', cancelled_at = SYSUTCDATETIME(), cancel_reason = @reason
            WHERE receipt_id = @id AND company_id = @cid AND status = 'active'`);
  if (r.rowsAffected[0] !== 1) throw notFound('Receipt not found or already cancelled');
  await audit(user, 'receipt.cancel', { entityId: receiptId, newValues: { reason } });
}

// The public page's data (GET /r/:token).
async function byToken(token) {
  const pool = await getPool();
  const r = await pool.request().input('t', sql.Char(16), token)
    .query(`${LIST_SQL} WHERE r.receipt_token = @t`);
  return r.recordset[0] ? withSettlement(pool, r.recordset[0]) : null;
}

module.exports = { create, list, get, cancel, byToken };
