// Orders. Replaces sp_orders (INSERT_ORDER / INSERT_ORDER_ITEM / getOrders /
// getOrderList / markDelivered). The old route inserted the order and each
// line as separate, untransacted calls and trusted client totals.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { clientTimeIst, nowIst } = require('../lib/dates');
const { priceOrder, toRupees } = require('../lib/money');
const { applySchemes } = require('../lib/schemes');
const { assertOwned, assertShopFor } = require('./scope');
const priceLists = require('./priceLists');
const schemes = require('./schemes');
const stock = require('./stock');
const { notify } = require('../lib/notify');
const { toPaise } = require('../lib/money');
const ledger = require('./ledger');

const isDuplicate = err => err.number === 2627 || err.number === 2601;

async function findByClientId(requester, companyId, clientOrderId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('co', sql.NVarChar(64), clientOrderId)
    .query('SELECT order_id FROM order_book.orders WHERE company_id = @cid AND client_order_id = @co');
  return r.recordset[0] ? r.recordset[0].order_id : null;
}

// Catalogue rows for every line, scoped to the company: validation, the
// name/unit snapshot, box size and tax. Throws 404/400 for a bad line.
async function catalogueFor(tx, companyId, items) {
  const cats = [];
  for (const [i, item] of items.entries()) {
    const r = await tx.request().input('pid', sql.Int, item.product_id).input('sid', sql.Int, item.sub_item_id)
      .input('cid', sql.NVarChar(30), companyId).query(`
        SELECT p.product_name, p.quantity_per_box AS product_qpb, p.hsn_code, p.tax_rate, p.price_inclusive_tax,
               ps.measuring_unit, ps.available_unit, ps.sub_item_id, ps.quantity_per_box AS unit_qpb, ps.mrp
        FROM dbo.products p
        LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = @sid AND ps.product_id = p.product_id
        WHERE p.product_id = @pid AND p.company_id = @cid`);
    const cat = r.recordset[0];
    if (!cat) throw notFound(`Product ${item.product_id} not found`);
    if (item.sub_item_id && !cat.sub_item_id) throw notFound(`Product unit ${item.sub_item_id} not found`);
    cat.qpb = cat.unit_qpb || cat.product_qpb || null;
    if (item.loose_qty && !cat.qpb) throw badRequest(`items[${i}]: loose pieces need a product with a box size`);
    if (item.loose_qty && item.loose_qty >= cat.qpb) throw badRequest(`items[${i}].loose_qty must be less than the box size (${cat.qpb})`);
    cats.push(cat);
  }
  return cats;
}

// Prices lines as the server does (src/lib/money.js): employees who may not
// edit prices get the list price and no discounts (as Billing's
// applyLineOverrides; a unit with no price keeps the typed one), and lines
// are taxed when GST is on. Tax comes from the catalogue, or with
// taxFromLine from each line's own tax_rate/hsn_code (a van sale keeps the
// rate the SO printed). Trade schemes live on `date` (default today, IST)
// then set line and order discounts and add free lines (lib/schemes.js).
// Returns { lines, cats, orderDiscount, priced, gst, schemes }: lines and
// cats carry the free lines at the end.
async function priceLines(tx, user, shopId, items, cats, discount, { taxFromLine = false, date } = {}) {
  const co = (await tx.request().input('cid', sql.NVarChar(30), user.company_id)
    .query('SELECT gst_enabled, staff_can_edit_price FROM order_book.company WHERE company_id = @cid')).recordset[0];
  const listPrices = await priceLists.unitPrices(tx, user.company_id, shopId, items.map(it => it.sub_item_id).filter(Boolean));
  const fixed = user.kind === 'employee' && !co.staff_can_edit_price;
  const lines = items.map((item, i) => {
    const list = item.sub_item_id ? listPrices.get(item.sub_item_id) ?? null : null;
    return {
      ...item,
      price: fixed && list != null ? list : item.price,
      list_price: list,
      discount_pct: fixed ? 0 : item.discount_pct || 0,
      discount_amount: fixed ? 0 : item.discount_amount || 0,
      qty_per_box: cats[i].qpb,
      tax_rate: !co.gst_enabled ? null : taxFromLine ? item.tax_rate ?? null : cats[i].tax_rate,
      hsn_code: taxFromLine ? item.hsn_code ?? cats[i].hsn_code : cats[i].hsn_code,
      inclusive: cats[i].price_inclusive_tax,
    };
  });
  const typed = {
    discount_pct: fixed ? 0 : discount.discount_pct || 0,
    discount_amount: fixed ? 0 : discount.discount_amount || 0,
  };
  const ctx = await schemes.forShop(tx, user.company_id, shopId);
  const day = date ?? nowIst().toISOString().slice(0, 10);
  const s = applySchemes(lines, ctx.schemes, { date: day, shop: ctx.shop, units: ctx.units }, typed);
  const free = s.lines.filter(l => l.free);
  const freeCats = free.length ? await catalogueFor(tx, user.company_id, free) : [];
  const all = [...s.lines.filter(l => !l.free), ...free.map((l, i) => ({
    ...l, list_price: null, qty_per_box: freeCats[i].qpb,
    tax_rate: co.gst_enabled ? freeCats[i].tax_rate : null, hsn_code: freeCats[i].hsn_code, inclusive: freeCats[i].price_inclusive_tax,
  }))];
  return {
    lines: all, cats: [...cats, ...freeCats], orderDiscount: s.order, schemes: s.applied,
    priced: priceOrder(all, { gst: co.gst_enabled, ...s.order }), gst: co.gst_enabled,
  };
}

// Writes a priced order and its lines; returns the order id. o: { employeeId,
// shopId, orderDate, clientOrderId, notes, lines, cats, priced, orderDiscount,
// delivered, source }.
async function insertOrder(tx, user, o) {
  const r = await tx.request()
    .input('emp', sql.Int, o.employeeId).input('shop', sql.Int, o.shopId)
    .input('date', sql.DateTime, clientTimeIst(o.orderDate))
    .input('total', sql.Decimal(10, 2), toRupees(o.priced.total))
    .input('subtotal', sql.Decimal(12, 2), toRupees(o.priced.subtotal))
    .input('disc', sql.Decimal(12, 2), toRupees(o.priced.discount))
    .input('tax', sql.Decimal(12, 2), toRupees(o.priced.tax))
    .input('odpct', sql.Decimal(5, 2), o.orderDiscount.discount_pct)
    .input('odamt', sql.Decimal(12, 2), o.orderDiscount.discount_amount)
    .input('notes', sql.NVarChar(500), o.notes ?? null)
    .input('delivered', sql.Int, o.delivered ? 1 : 0)
    .input('cid', sql.NVarChar(30), user.company_id).input('co', sql.NVarChar(64), o.clientOrderId ?? null)
    .input('now', sql.DateTime, nowIst()).input('source', sql.NVarChar(10), o.source ?? 'field')
    .query(`INSERT INTO order_book.orders (employee_id, shop_id, order_date, total_price, company_id, is_delivered,
              delivered_on, client_order_id, created_at, subtotal, discount_amount, tax_amount, notes,
              order_discount_pct, order_discount_amount, source)
            OUTPUT inserted.order_id
            VALUES (@emp, @shop, @date, @total, @cid, @delivered, CASE WHEN @delivered = 1 THEN @now END,
              @co, @now, @subtotal, @disc, @tax, @notes, @odpct, @odamt, @source)`);
  const id = r.recordset[0].order_id;
  for (const [i, l] of o.lines.entries()) {
    const p = o.priced.lines[i];
    const cat = o.cats[i];
    await tx.request().input('oid', sql.Int, id).input('pid', sql.Int, l.product_id).input('sid', sql.Int, l.sub_item_id)
      .input('qty', sql.Int, l.quantity).input('price', sql.Decimal(10, 2), l.price)
      .input('total', sql.Decimal(10, 2), toRupees(p.total))
      .input('pname', sql.NVarChar(100), cat.product_name).input('mu', sql.NVarChar(50), cat.measuring_unit)
      .input('au', sql.Decimal(10, 2), cat.available_unit)
      .input('loose', sql.Int, l.loose_qty || 0).input('qpb', sql.Int, l.qty_per_box)
      .input('list', sql.Decimal(10, 2), l.list_price).input('dpct', sql.Decimal(5, 2), l.discount_pct || 0)
      .input('ldamt', sql.Decimal(12, 2), l.discount_amount || 0)
      .input('damt', sql.Decimal(12, 2), toRupees(p.line_discount + p.order_discount))
      .input('rate', sql.Decimal(5, 2), l.tax_rate).input('hsn', sql.NVarChar(8), l.hsn_code)
      .input('taxable', sql.Decimal(12, 2), toRupees(p.taxable)).input('tax', sql.Decimal(12, 2), toRupees(p.tax))
      .input('scheme', sql.Int, l.scheme_id ?? null)
      .query(`INSERT INTO order_book.order_items (order_id, product_id, sub_item_id, quantity, price, total_price,
                product_name, measuring_unit, available_unit, loose_qty, qty_per_box, list_price, discount_pct,
                line_discount_amount, discount_amount, tax_rate, hsn_code, taxable_amount, tax_amount, scheme_id)
              VALUES (@oid, @pid, @sid, @qty, @price, @total, @pname, @mu, @au, @loose, @qpb, @list, @dpct,
                @ldamt, @damt, @rate, @hsn, @taxable, @tax, @scheme)`);
  }
  return id;
}

// Order approval (Phase 9, migration 034): why an order placed by staff must
// wait for an admin, or null. On only once the company sets an approval
// amount: then an order over it, or one taking the shop over its credit limit
// (balance + this order), waits. Without one a credit limit only warns.
async function approvalReason(tx, companyId, shopId, totalPaise) {
  const r = (await tx.request().input('cid', sql.NVarChar(30), companyId).input('shop', sql.Int, shopId).query(`
    SELECT c.approval_over_amount, s.credit_limit FROM order_book.company c
    JOIN dbo.shop_details s ON s.shop_id = @shop AND s.company_id = c.company_id WHERE c.company_id = @cid`)).recordset[0];
  if (!r || r.approval_over_amount == null) return null;
  if (totalPaise > toPaise(r.approval_over_amount)) {
    return `Over Rs.${Number(r.approval_over_amount).toFixed(2)}`;
  }
  if (r.credit_limit != null && (await ledger.balanceOf(tx, companyId, shopId)) + totalPaise > toPaise(r.credit_limit)) {
    return 'Over the shop\'s credit limit';
  }
  return null;
}

// Returns { orderId, created }. A repeat with the same client_order_id (the
// app's offline localOrderId) returns the existing order and created=false.
// source: 'portal' or 'quotation' when placed from one (never from the request).
async function create(user, b, { source = 'field' } = {}) {
  const pool = await getPool();
  if (b.client_order_id) {
    const existing = await findByClientId(pool, user.company_id, b.client_order_id);
    if (existing) return { orderId: existing, created: false };
  }
  const employeeId = user.kind === 'employee' ? user.id : b.employee_id;
  if (!employeeId) throw badRequest('employee_id is required');
  try {
    const orderId = await withTransaction(async tx => {
      if (user.kind === 'admin') await assertOwned(tx, 'employee', employeeId, user.company_id, 'employee');
      await assertShopFor(tx, user, b.shop_id);
      const { lines, cats, priced, orderDiscount } = await priceLines(tx, user, b.shop_id, b.items,
        await catalogueFor(tx, user.company_id, b.items), b, { date: clientTimeIst(b.order_date).toISOString().slice(0, 10) });
      const id = await insertOrder(tx, user, {
        employeeId, shopId: b.shop_id, orderDate: b.order_date, clientOrderId: b.client_order_id,
        notes: b.notes, lines, cats, priced, orderDiscount, source,
      });
      // An admin's own order (or an accepted online one) needs no approval.
      const why = user.kind === 'admin' ? null : await approvalReason(tx, user.company_id, b.shop_id, priced.total);
      if (why) {
        await tx.request().input('id', sql.Int, id).input('why', sql.NVarChar(200), why)
          .query("UPDATE order_book.orders SET approval_status = 'pending', approval_reason = @why WHERE order_id = @id");
      }
      return id;
    });
    await audit(user, 'order.create', { entityId: orderId, newValues: { shop_id: b.shop_id, lines: b.items.length } });
    const o = (await pool.request().input('id', sql.Int, orderId).query(`SELECT o.total_price, o.approval_status, o.approval_reason,
        s.shop_name, e.emp_name
      FROM order_book.orders o LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
      WHERE o.order_id = @id`)).recordset[0];
    const waits = o.approval_status === 'pending';
    await notify({ company_id: user.company_id, to: 'admin', type: waits ? 'order.approval' : 'order.new', ref_type: 'order', ref_id: orderId,
      title: `${waits ? 'Order to approve' : 'New order'} from ${o.shop_name ?? 'a shop'}`,
      body: `${o.emp_name ?? ''} · Rs.${Number(o.total_price).toFixed(2)}${waits ? ` · ${o.approval_reason}` : ''}` });
    return { orderId, created: true };
  } catch (err) {
    // Two retries of the same offline order raced; the other one won.
    if (isDuplicate(err) && b.client_order_id) {
      const existing = await findByClientId(pool, user.company_id, b.client_order_id);
      if (existing) return { orderId: existing, created: false };
    }
    throw err;
  }
}

// One row per order line (the columns order_details_vw exposed), with
// snapshot labels preferred over the live catalogue.
const LINES_SQL = `
  SELECT o.order_id, o.order_date, o.shop_id, s.shop_name, o.total_price AS order_total_price, o.employee_id,
         e.emp_name, o.company_id, s.address, s.owner_name, s.mobile_no, s.type, rg.region_name,
         o.is_delivered, o.delivered_on, o.client_order_id,
         o.subtotal, o.discount_amount AS order_discount_amount, o.tax_amount AS order_tax_amount, o.notes,
         o.cancelled_at, o.cancel_reason, o.invoice_id, o.source, o.approval_status, o.approval_reason,
         oi.order_item_id, oi.product_id, COALESCE(oi.product_name, p.product_name) AS product_name, p.product_type,
         oi.sub_item_id, oi.quantity, oi.price AS product_price, oi.total_price AS item_total_price,
         COALESCE(oi.measuring_unit, ps.measuring_unit) AS measuring_unit, COALESCE(oi.available_unit, ps.available_unit) AS available_unit,
         oi.loose_qty, oi.qty_per_box, oi.list_price, oi.discount_pct, oi.discount_amount, oi.tax_rate, oi.hsn_code,
         oi.taxable_amount, oi.tax_amount, oi.scheme_id
  FROM order_book.orders o
  JOIN order_book.order_items oi ON oi.order_id = o.order_id
  LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
  LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
  LEFT JOIN dbo.products p ON p.product_id = oi.product_id
  LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = oi.sub_item_id`;

// Derived, never stored (migration 019): cancelled -> delivered -> invoiced ->
// pending_approval (migration 034) -> booked.
const statusOf = r => (r.cancelled_at ? 'cancelled' : r.is_delivered === 1 ? 'delivered' : r.invoice_id ? 'invoiced'
  : r.approval_status === 'pending' ? 'pending_approval' : 'booked');

function group(rows) {
  const orders = new Map();
  for (const r of rows) {
    if (!orders.has(r.order_id)) {
      orders.set(r.order_id, {
        order_id: r.order_id, order_date: r.order_date, shop_id: r.shop_id, shop_name: r.shop_name,
        employee_id: r.employee_id, emp_name: r.emp_name, total_price: r.order_total_price, company_id: r.company_id,
        address: r.address, owner_name: r.owner_name, mobile_no: r.mobile_no, region_name: r.region_name, type: r.type,
        is_delivered: r.is_delivered, delivered_on: r.delivered_on, localOrderId: r.client_order_id,
        status: statusOf(r), subtotal: r.subtotal, discount_total: r.order_discount_amount, tax_amount: r.order_tax_amount,
        notes: r.notes, cancelled_at: r.cancelled_at, cancel_reason: r.cancel_reason, invoice_id: r.invoice_id,
        source: r.source, approval_status: r.approval_status, approval_reason: r.approval_reason, items: [],
      });
    }
    orders.get(r.order_id).items.push({
      order_item_id: r.order_item_id, product_id: r.product_id, product_name: r.product_name, product_type: r.product_type,
      sub_item_id: r.sub_item_id, quantity: r.quantity, price: r.product_price, total_price: r.item_total_price,
      measuring_unit: r.measuring_unit, available_unit: r.available_unit,
      loose_qty: r.loose_qty, qty_per_box: r.qty_per_box, list_price: r.list_price, discount_pct: r.discount_pct,
      discount_total: r.discount_amount, tax_rate: r.tax_rate, hsn_code: r.hsn_code,
      taxable_amount: r.taxable_amount, tax_amount: r.tax_amount,
    });
  }
  return [...orders.values()];
}

async function listCompany(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .query(`${LINES_SQL} WHERE o.company_id = @cid ORDER BY o.order_date DESC, o.order_id DESC, oi.order_item_id`);
  return group(r.recordset);
}

// The employee's orders in the current (India) calendar month.
async function listMine(user) {
  const now = nowIst();
  const monthStart = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
  const pool = await getPool();
  const r = await pool.request().input('emp', sql.Int, user.id).input('cid', sql.NVarChar(30), user.company_id)
    .input('from', sql.DateTime, monthStart)
    .query(`${LINES_SQL} WHERE o.employee_id = @emp AND o.company_id = @cid AND o.order_date >= @from
            ORDER BY o.order_date DESC, o.order_id DESC, oi.order_item_id`);
  return group(r.recordset);
}

// deliveries: [{ order_id, delivered_on: Date }]. Admins may mark any order of
// their company; employees only orders they placed. All or nothing.
async function markDelivered(user, deliveries) {
  await withTransaction(async tx => {
    // With invoicing on, an order is invoiced before it is delivered (Phase 2).
    const co = (await tx.request().input('cid', sql.NVarChar(30), user.company_id)
      .query('SELECT invoicing_enabled FROM order_book.company WHERE company_id = @cid')).recordset[0];
    for (const d of deliveries) {
      const r = await tx.request().input('id', sql.Int, d.order_id).input('cid', sql.NVarChar(30), user.company_id)
        .input('emp', sql.Int, user.kind === 'employee' ? user.id : null).input('on', sql.DateTime2, d.delivered_on)
        .input('inv', sql.Bit, co.invoicing_enabled)
        .query(`UPDATE order_book.orders SET is_delivered = 1, delivered_on = @on
                WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp)
                  AND cancelled_at IS NULL AND (@inv = 0 OR invoice_id IS NOT NULL) AND ISNULL(approval_status, '') <> 'pending'`);
      if (r.rowsAffected[0] !== 1) {
        const p = (await tx.request().input('id', sql.Int, d.order_id).input('cid', sql.NVarChar(30), user.company_id)
          .query('SELECT approval_status FROM order_book.orders WHERE order_id = @id AND company_id = @cid')).recordset[0];
        if (p?.approval_status === 'pending') throw conflict(`Order ${d.order_id} is waiting for approval.`, 'APPROVAL_PENDING');
        if (co.invoicing_enabled) {
          const o = (await tx.request().input('id', sql.Int, d.order_id).input('cid', sql.NVarChar(30), user.company_id)
            .query('SELECT invoice_id, cancelled_at FROM order_book.orders WHERE order_id = @id AND company_id = @cid')).recordset[0];
          if (o && !o.cancelled_at && !o.invoice_id) {
            throw conflict(`Order ${d.order_id} needs an invoice before it is delivered.`, 'INVOICE_REQUIRED');
          }
        }
        throw notFound(`Order ${d.order_id} not found or cancelled`);
      }
      // Invoicing off: the goods leave stock on delivery (on: with the invoice).
      if (!co.invoicing_enabled) await stock.outForOrder(tx, user, d.order_id);
    }
  });
  await audit(user, 'order.deliver', { newValues: { order_ids: deliveries.map(d => d.order_id) } });
  if (user.kind === 'admin') {
    const pool = await getPool();
    for (const d of deliveries) {
      const o = (await pool.request().input('id', sql.Int, d.order_id).query(`SELECT o.employee_id, s.shop_name FROM order_book.orders o
        LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id WHERE o.order_id = @id`)).recordset[0];
      if (o?.employee_id) {
        await notify({ company_id: user.company_id, to: { kind: 'employee', id: o.employee_id }, type: 'order.delivered',
          ref_type: 'order', ref_id: d.order_id, title: 'Order delivered', body: o.shop_name });
      }
    }
  }
}

// Admins any order of the company; employees only their own. Only an order
// not yet delivered or invoiced can be cancelled; it then stays in the lists
// with status 'cancelled'.
async function cancel(user, orderId, reason) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, orderId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null).input('reason', sql.NVarChar(200), reason)
    .query(`UPDATE order_book.orders SET cancelled_at = SYSUTCDATETIME(), cancel_reason = @reason
            OUTPUT inserted.order_id
            WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp)
              AND cancelled_at IS NULL AND ISNULL(is_delivered, 0) = 0 AND invoice_id IS NULL;
            SELECT cancelled_at, is_delivered, invoice_id FROM order_book.orders
            WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp);`);
  if (!r.recordsets[0].length) {
    const cur = r.recordsets[1][0];
    if (!cur) throw notFound('Order not found');
    const why = cur.cancelled_at ? 'It is already cancelled.' : cur.is_delivered === 1 ? 'It is delivered.' : 'It is invoiced.';
    throw conflict(`This order can't be cancelled. ${why}`, 'ORDER_NOT_CANCELLABLE');
  }
  await audit(user, 'order.cancel', { entityId: orderId, newValues: { reason } });
}

// Admin: approve a waiting order, or reject it (that cancels it). The SO is told.
async function decide(user, orderId, approve, note) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, orderId).input('cid', sql.NVarChar(30), user.company_id)
    .input('st', sql.NVarChar(10), approve ? 'approved' : 'rejected').input('by', sql.Int, user.id)
    .input('note', sql.NVarChar(200), note ?? null).query(`
      UPDATE order_book.orders SET approval_status = @st, approved_by = @by, approved_at = SYSUTCDATETIME(),
        approval_reason = COALESCE(@note, approval_reason),
        cancelled_at = CASE WHEN @st = 'rejected' THEN SYSUTCDATETIME() ELSE cancelled_at END,
        cancel_reason = CASE WHEN @st = 'rejected' THEN LEFT(CONCAT(N'Rejected', CASE WHEN @note IS NULL THEN N'' ELSE CONCAT(N': ', @note) END), 200) ELSE cancel_reason END
      OUTPUT inserted.employee_id
      WHERE order_id = @id AND company_id = @cid AND approval_status = 'pending' AND cancelled_at IS NULL`);
  if (!r.recordset.length) throw conflict('This order is not waiting for approval.', 'NOT_PENDING');
  await audit(user, approve ? 'order.approve' : 'order.reject', { entityId: orderId, label: note });
  const emp = r.recordset[0].employee_id;
  if (emp) {
    const s = (await pool.request().input('id', sql.Int, orderId).query(`SELECT s.shop_name FROM order_book.orders o
      LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id WHERE o.order_id = @id`)).recordset[0];
    await notify({ company_id: user.company_id, to: { kind: 'employee', id: emp }, type: approve ? 'order.approved' : 'order.rejected',
      ref_type: 'order', ref_id: orderId, title: `Order ${approve ? 'approved' : 'rejected'}`,
      body: [s?.shop_name, note].filter(Boolean).join(' · ') || null });
  }
}

module.exports = { create, listCompany, listMine, markDelivered, cancel, decide, catalogueFor, priceLines, insertOrder, findByClientId };
