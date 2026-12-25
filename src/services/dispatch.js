// Dispatch and load sheets (FEATURE_PLAN.md Phase 9, migration 033). The
// admin puts invoices on a vehicle for a day; the load sheet is what to load
// (boxes and pieces per unit). Whoever delivers marks each invoice:
// - delivered: the order is marked delivered;
// - partial: a credit note (office series, restocked) for what came back,
//   and the order is marked delivered;
// - refused: the invoice is cancelled (stock back, the order back to booked,
//   so it can be invoiced and dispatched again).
// An invoice not reached stays unmarked and can go in a later dispatch.
const { sql, getPool, withTransaction } = require('../db');
const { notFound, conflict, forbidden } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { notify } = require('../lib/notify');
const { nowIst } = require('../lib/dates');
const { assertOwned } = require('./scope');
const creditNotes = require('./creditNotes');
const invoices = require('./invoices');

const LIST_SQL = `
  SELECT d.dispatch_id, d.dispatch_date, d.vehicle_no, d.employee_id, e.emp_name, d.notes, d.status, d.created_at, d.closed_at,
         COUNT(di.invoice_id) AS invoices,
         SUM(CASE WHEN di.delivery_status = 'delivered' THEN 1 ELSE 0 END) AS delivered,
         SUM(CASE WHEN di.delivery_status = 'partial' THEN 1 ELSE 0 END) AS partial,
         SUM(CASE WHEN di.delivery_status = 'refused' THEN 1 ELSE 0 END) AS refused,
         ISNULL(SUM(i.total), 0) AS value
  FROM order_book.dispatches d
  LEFT JOIN dbo.employee_login e ON e.emp_id = d.employee_id
  LEFT JOIN order_book.dispatch_invoices di ON di.dispatch_id = d.dispatch_id
  LEFT JOIN order_book.invoices i ON i.invoice_id = di.invoice_id`;
const GROUP = 'GROUP BY d.dispatch_id, d.dispatch_date, d.vehicle_no, d.employee_id, e.emp_name, d.notes, d.status, d.created_at, d.closed_at';

// q: { from, to }. Admins every dispatch; field users the ones they deliver.
async function list(user, { from, to }) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('from', sql.Date, from)
    .input('to', sql.Date, to).input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .query(`${LIST_SQL} WHERE d.company_id = @cid AND d.dispatch_date BETWEEN @from AND @to
              AND (@emp IS NULL OR d.employee_id = @emp) ${GROUP} ORDER BY d.dispatch_date DESC, d.dispatch_id DESC`);
  return r.recordset;
}

async function head(requester, user, id) {
  const r = await requester.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query(`${LIST_SQL} WHERE d.dispatch_id = @id AND d.company_id = @cid ${GROUP}`);
  const d = r.recordset[0];
  if (!d || (user.kind === 'employee' && d.employee_id !== user.id)) throw notFound('Dispatch not found');
  return d;
}

// One dispatch: its invoices in drop order and the load sheet.
async function get(user, id) {
  const pool = await getPool();
  const d = await head(pool, user, id);
  const inv = await pool.request().input('id', sql.Int, id).query(`
    SELECT di.invoice_id, di.seq, di.delivery_status, di.delivered_at, di.note, di.pod_url, di.cn_id, c.cn_no,
           i.invoice_no, i.invoice_date, i.total, i.status AS invoice_status, i.order_id,
           s.shop_id, s.shop_name, s.owner_name, s.address, s.mobile_no, s.latitude, s.longitude
    FROM order_book.dispatch_invoices di
    JOIN order_book.invoices i ON i.invoice_id = di.invoice_id
    JOIN dbo.shop_details s ON s.shop_id = i.shop_id
    LEFT JOIN order_book.credit_notes c ON c.cn_id = di.cn_id
    WHERE di.dispatch_id = @id ORDER BY di.seq`);
  const items = await pool.request().input('id', sql.Int, id).query(`
    SELECT ii.invoice_id, ii.invoice_item_id, ii.product_id, ii.sub_item_id, ii.product_name, ii.measuring_unit,
           ii.available_unit, ii.qty_per_box, ii.quantity, ii.loose_qty, ii.price
    FROM order_book.dispatch_invoices di
    JOIN order_book.invoices i ON i.invoice_id = di.invoice_id AND i.status = 'active'
    JOIN order_book.invoice_items ii ON ii.invoice_id = i.invoice_id
    WHERE di.dispatch_id = @id ORDER BY ii.product_name, ii.sub_item_id`);
  // The load sheet: pieces per unit across the active invoices, as boxes + pieces.
  const load = new Map();
  for (const it of items.recordset) {
    const k = `${it.product_id}|${it.sub_item_id ?? ''}`;
    const row = load.get(k) ?? { product_id: it.product_id, sub_item_id: it.sub_item_id, product_name: it.product_name,
      measuring_unit: it.measuring_unit, available_unit: it.available_unit, qty_per_box: it.qty_per_box, pieces: 0 };
    row.pieces += it.qty_per_box ? it.quantity * it.qty_per_box + it.loose_qty : it.quantity;
    load.set(k, row);
  }
  const byInvoice = new Map();
  for (const it of items.recordset) (byInvoice.get(it.invoice_id) ?? byInvoice.set(it.invoice_id, []).get(it.invoice_id)).push(it);
  return {
    ...d,
    invoices: inv.recordset.map(i => ({ ...i, items: byInvoice.get(i.invoice_id) ?? [] })),
    load_sheet: [...load.values()].map(r => ({
      ...r, boxes: r.qty_per_box ? Math.floor(r.pieces / r.qty_per_box) : null, loose: r.qty_per_box ? r.pieces % r.qty_per_box : null,
    })),
  };
}

// An invoice can ride if it is active, its order is not delivered, and it is
// not on an open dispatch or already marked on any.
async function assertFree(tx, companyId, invoiceId) {
  const r = await tx.request().input('id', sql.Int, invoiceId).input('cid', sql.NVarChar(30), companyId).query(`
      SELECT i.invoice_no, i.status, o.is_delivered,
             (SELECT COUNT(*) FROM order_book.dispatch_invoices di JOIN order_book.dispatches d ON d.dispatch_id = di.dispatch_id
              WHERE di.invoice_id = i.invoice_id AND (di.delivery_status IS NOT NULL OR d.status = 'open')) AS busy
      FROM order_book.invoices i WITH (UPDLOCK) LEFT JOIN order_book.orders o ON o.order_id = i.order_id
      WHERE i.invoice_id = @id AND i.company_id = @cid`);
  const i = r.recordset[0];
  if (!i) throw notFound(`Invoice ${invoiceId} not found`);
  if (i.status !== 'active') throw conflict(`Invoice ${i.invoice_no} is cancelled.`, 'INVOICE_CANCELLED');
  if (i.is_delivered === 1) throw conflict(`Invoice ${i.invoice_no} is already delivered.`, 'ALREADY_DELIVERED');
  if (i.busy) throw conflict(`Invoice ${i.invoice_no} is already on a dispatch.`, 'ON_DISPATCH');
}

async function addTo(tx, user, dispatchId, invoiceIds) {
  const last = (await tx.request().input('id', sql.Int, dispatchId)
    .query('SELECT ISNULL(MAX(seq), 0) AS n FROM order_book.dispatch_invoices WHERE dispatch_id = @id')).recordset[0].n;
  for (const [i, invoiceId] of invoiceIds.entries()) {
    await assertFree(tx, user.company_id, invoiceId);
    await tx.request().input('d', sql.Int, dispatchId).input('i', sql.Int, invoiceId).input('seq', sql.Int, last + i + 1)
      .query('INSERT INTO order_book.dispatch_invoices (dispatch_id, invoice_id, seq) VALUES (@d, @i, @seq)');
  }
}

// b: { dispatch_date, vehicle_no, employee_id, notes, invoice_ids }.
async function create(user, b) {
  const id = await withTransaction(async tx => {
    const co = (await tx.request().input('cid', sql.NVarChar(30), user.company_id)
      .query('SELECT invoicing_enabled FROM order_book.company WHERE company_id = @cid')).recordset[0];
    if (!co?.invoicing_enabled) throw conflict('Dispatch works with invoices. Turn invoicing on first.', 'INVOICING_OFF');
    if (b.employee_id) await assertOwned(tx, 'employee', b.employee_id, user.company_id, 'employee');
    const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('date', sql.Date, b.dispatch_date)
      .input('veh', sql.NVarChar(20), b.vehicle_no ?? null).input('emp', sql.Int, b.employee_id ?? null)
      .input('notes', sql.NVarChar(300), b.notes ?? null).input('by', sql.Int, user.id)
      .query(`INSERT INTO order_book.dispatches (company_id, dispatch_date, vehicle_no, employee_id, notes, created_by)
              OUTPUT inserted.dispatch_id VALUES (@cid, @date, @veh, @emp, @notes, @by)`);
    const dispatchId = r.recordset[0].dispatch_id;
    await addTo(tx, user, dispatchId, b.invoice_ids);
    return dispatchId;
  });
  await audit(user, 'dispatch.create', { entityId: id, newValues: { invoices: b.invoice_ids.length, vehicle_no: b.vehicle_no } });
  if (b.employee_id) {
    await notify({ company_id: user.company_id, to: { kind: 'employee', id: b.employee_id }, type: 'dispatch.new', ref_type: 'dispatch',
      ref_id: id, title: 'Deliveries for you', body: `${b.invoice_ids.length} invoices on ${b.dispatch_date}${b.vehicle_no ? ` (${b.vehicle_no})` : ''}` });
  }
  return id;
}

async function openDispatch(tx, user, id) {
  const d = (await tx.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query('SELECT dispatch_id, status, employee_id FROM order_book.dispatches WITH (UPDLOCK) WHERE dispatch_id = @id AND company_id = @cid')).recordset[0];
  if (!d || (user.kind === 'employee' && d.employee_id !== user.id)) throw notFound('Dispatch not found');
  if (d.status !== 'open') throw conflict('This dispatch is closed.', 'DISPATCH_CLOSED');
  return d;
}

async function addInvoices(user, id, invoiceIds) {
  await withTransaction(async tx => {
    await openDispatch(tx, user, id);
    await addTo(tx, user, id, invoiceIds);
  });
}

async function removeInvoice(user, id, invoiceId) {
  await withTransaction(async tx => {
    await openDispatch(tx, user, id);
    const r = await tx.request().input('d', sql.Int, id).input('i', sql.Int, invoiceId)
      .query('DELETE FROM order_book.dispatch_invoices WHERE dispatch_id = @d AND invoice_id = @i AND delivery_status IS NULL');
    if (r.rowsAffected[0] !== 1) throw conflict('That invoice is not on this dispatch, or it is already marked.', 'NOT_REMOVABLE');
  });
}

// b: { status: delivered | partial | refused, returns (partial): [{ invoice_item_id, quantity, loose_qty }],
// note, latitude, longitude }. Admin, or the person delivering.
async function deliver(user, id, invoiceId, b) {
  const pool = await getPool();
  const claim = await withTransaction(async tx => {
    await openDispatch(tx, user, id);
    const r = await tx.request().input('d', sql.Int, id).input('i', sql.Int, invoiceId).input('st', sql.NVarChar(10), b.status)
      .input('note', sql.NVarChar(200), b.note ?? null).input('lat', sql.Decimal(10, 6), b.latitude ?? null)
      .input('lng', sql.Decimal(10, 6), b.longitude ?? null).input('kind', sql.NVarChar(10), user.kind).input('by', sql.Int, user.id)
      .query(`UPDATE order_book.dispatch_invoices SET delivery_status = @st, delivered_at = SYSUTCDATETIME(), note = @note,
                latitude = @lat, longitude = @lng, delivered_by_kind = @kind, delivered_by_id = @by
              OUTPUT inserted.invoice_id
              WHERE dispatch_id = @d AND invoice_id = @i AND delivery_status IS NULL`);
    if (!r.recordset.length) throw conflict('That invoice is not on this dispatch, or it is already marked.', 'ALREADY_MARKED');
    return (await tx.request().input('i', sql.Int, invoiceId).query(`
      SELECT i.invoice_no, i.order_id, i.employee_id, s.shop_name FROM order_book.invoices i
      JOIN dbo.shop_details s ON s.shop_id = i.shop_id WHERE i.invoice_id = @i`)).recordset[0];
  });
  const undo = () => pool.request().input('d', sql.Int, id).input('i', sql.Int, invoiceId).query(`
    UPDATE order_book.dispatch_invoices SET delivery_status = NULL, delivered_at = NULL, delivered_by_kind = NULL,
      delivered_by_id = NULL WHERE dispatch_id = @d AND invoice_id = @i AND cn_id IS NULL`);
  let cnId = null;
  try {
    if (b.status === 'partial') {
      ({ cnId } = await creditNotes.create(user, {
        client_cn_id: `dispatch-${id}-${invoiceId}`, invoice_id: invoiceId, reason: 'other', settle_mode: 'adjust',
        notes: `Short delivery (dispatch ${id})${b.note ? `: ${b.note}` : ''}`,
        lines: b.returns.map(l => ({ ...l, restock: true })),
      }, { office: true }));
    } else if (b.status === 'refused') {
      await invoices.cancel(user, invoiceId, `Refused at delivery (dispatch ${id})${b.note ? `: ${b.note}` : ''}`.slice(0, 200));
    }
  } catch (err) {
    await undo();
    throw err;
  }
  if (b.status !== 'refused' && claim.order_id) {
    await pool.request().input('o', sql.Int, claim.order_id).input('on', sql.DateTime2, nowIst())
      .query('UPDATE order_book.orders SET is_delivered = 1, delivered_on = @on WHERE order_id = @o AND cancelled_at IS NULL');
  }
  if (cnId) {
    await pool.request().input('d', sql.Int, id).input('i', sql.Int, invoiceId).input('cn', sql.Int, cnId)
      .query('UPDATE order_book.dispatch_invoices SET cn_id = @cn WHERE dispatch_id = @d AND invoice_id = @i');
  }
  await audit(user, 'dispatch.deliver', { entityId: id, label: claim.invoice_no, newValues: { status: b.status, cn_id: cnId } });
  if (claim.employee_id && claim.employee_id !== (user.kind === 'employee' ? user.id : null)) {
    await notify({ company_id: user.company_id, to: { kind: 'employee', id: claim.employee_id },
      type: b.status === 'refused' ? 'dispatch.refused' : 'order.delivered', ref_type: 'invoice', ref_id: invoiceId,
      title: b.status === 'refused' ? `Refused: ${claim.invoice_no}` : `Delivered: ${claim.invoice_no}`,
      body: `${claim.shop_name ?? ''}${b.status === 'partial' ? ' (part came back)' : ''}` });
  }
  return { status: b.status, cn_id: cnId };
}

async function setPod(user, id, invoiceId, url) {
  const pool = await getPool();
  await head(pool, user, id);
  const r = await pool.request().input('d', sql.Int, id).input('i', sql.Int, invoiceId).input('url', sql.NVarChar(500), url)
    .query('UPDATE order_book.dispatch_invoices SET pod_url = @url WHERE dispatch_id = @d AND invoice_id = @i');
  if (r.rowsAffected[0] !== 1) throw notFound('That invoice is not on this dispatch');
}

async function close(user, id) {
  if (user.kind !== 'admin') throw forbidden('Only an admin closes a dispatch.');
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id).query(`
    UPDATE order_book.dispatches SET status = 'closed', closed_at = SYSUTCDATETIME()
    WHERE dispatch_id = @id AND company_id = @cid AND status = 'open'`);
  if (r.rowsAffected[0] !== 1) throw conflict('Dispatch not found or already closed.', 'DISPATCH_CLOSED');
  await audit(user, 'dispatch.close', { entityId: id });
}

// Active invoices not yet delivered and not on an open dispatch: what the admin can load.
async function ready(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT TOP 500 i.invoice_id, i.invoice_no, i.invoice_date, i.total, s.shop_id, s.shop_name, s.region_id, rg.region_name
    FROM order_book.invoices i
    JOIN dbo.shop_details s ON s.shop_id = i.shop_id
    LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
    LEFT JOIN order_book.orders o ON o.order_id = i.order_id
    WHERE i.company_id = @cid AND i.status = 'active' AND ISNULL(o.is_delivered, 0) = 0
      AND NOT EXISTS (SELECT 1 FROM order_book.dispatch_invoices di JOIN order_book.dispatches d ON d.dispatch_id = di.dispatch_id
                      WHERE di.invoice_id = i.invoice_id AND (di.delivery_status IS NOT NULL OR d.status = 'open'))
    ORDER BY rg.region_name, s.shop_name, i.invoice_id`);
  return r.recordset;
}

module.exports = { list, get, create, addInvoices, removeInvoice, deliver, setPod, close, ready };
