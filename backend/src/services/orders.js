// Orders. Replaces sp_orders (INSERT_ORDER / INSERT_ORDER_ITEM / getOrders /
// getOrderList / markDelivered). The old route inserted the order and each
// line as separate, untransacted calls and trusted client totals.
const { sql, getPool, withTransaction, contains, insertRows } = require('../db');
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
// One round trip for all the lines (was one per line).
async function catalogueFor(tx, companyId, items) {
  if (!items.length) return [];
  const id = v => (v == null ? null : Number(v));
  const pids = [...new Set(items.map(it => id(it.product_id)))];
  const sids = [...new Set(items.map(it => id(it.sub_item_id)).filter(Boolean))];
  const req = tx.request().input('cid', sql.NVarChar(30), companyId);
  pids.forEach((p, i) => req.input(`p${i}`, sql.Int, p));
  sids.forEach((s, i) => req.input(`s${i}`, sql.Int, s));
  const r = await req.query(`
    SELECT product_id, product_name, quantity_per_box AS product_qpb, hsn_code, tax_rate, price_inclusive_tax
    FROM dbo.products WHERE company_id = @cid AND product_id IN (${pids.map((_, i) => `@p${i}`).join(', ')});
    SELECT product_id, measuring_unit, available_unit, sub_item_id, quantity_per_box AS unit_qpb, mrp
    FROM dbo.product_subitems WHERE sub_item_id IN (${sids.length ? sids.map((_, i) => `@s${i}`).join(', ') : 'NULL'});`);
  const products = new Map(r.recordsets[0].map(p => [p.product_id, p]));
  const unitsById = new Map(r.recordsets[1].map(u => [u.sub_item_id, u]));
  const cats = [];
  for (const [i, item] of items.entries()) {
    const p = products.get(id(item.product_id));
    if (!p) throw notFound(`Product ${item.product_id} not found`);
    // The unit only counts when it belongs to this product.
    const found = item.sub_item_id ? unitsById.get(id(item.sub_item_id)) : null;
    const u = found && found.product_id === p.product_id ? found : null;
    const cat = {
      product_name: p.product_name, product_qpb: p.product_qpb, hsn_code: p.hsn_code, tax_rate: p.tax_rate,
      price_inclusive_tax: p.price_inclusive_tax, measuring_unit: u ? u.measuring_unit : null,
      available_unit: u ? u.available_unit : null, sub_item_id: u ? u.sub_item_id : null,
      unit_qpb: u ? u.unit_qpb : null, mrp: u ? u.mrp : null,
    };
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
// priceListId (the order's price_list_id): absent the shop's list, 0 unit
// prices, else that list when it is an active one of the company, else
// quietly the shop's (never a 4xx: an offline sync would drop the order).
// A price-0 line is a free one (manual, or a scheme's): never re-priced, no discounts.
// Returns { lines, cats, orderDiscount, priced, gst, schemes, priceListId
// (null: unit prices) }: lines and cats carry the free lines at the end.
async function priceLines(tx, user, shopId, items, cats, discount, { taxFromLine = false, date, priceListId = null } = {}) {
  const co = (await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('shop', sql.Int, shopId)
    .input('list', sql.Int, priceListId).query(`
      SELECT c.gst_enabled, c.staff_can_edit_price,
             CASE WHEN @list = 0 THEN NULL ELSE COALESCE(
               (SELECT price_list_id FROM order_book.price_lists WHERE price_list_id = @list AND company_id = @cid AND is_active = 1),
               (SELECT pl.price_list_id FROM dbo.shop_details s JOIN order_book.price_lists pl
                  ON pl.price_list_id = s.price_list_id AND pl.is_active = 1 WHERE s.shop_id = @shop AND s.company_id = @cid)) END AS price_list_id
      FROM order_book.company c WHERE c.company_id = @cid`)).recordset[0];
  const listPrices = await priceLists.unitPrices(tx, user.company_id, shopId, items.map(it => it.sub_item_id).filter(Boolean),
    co.price_list_id ?? 0);
  const fixed = user.kind === 'employee' && !co.staff_can_edit_price;
  const lines = items.map((item, i) => {
    const list = item.sub_item_id ? listPrices.get(item.sub_item_id) ?? null : null;
    const free = Number(item.price) === 0;
    return {
      ...item,
      price: fixed && list != null && !free ? list : item.price,
      list_price: list,
      discount_pct: fixed || free ? 0 : item.discount_pct || 0,
      discount_amount: fixed || free ? 0 : item.discount_amount || 0,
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
  // What each free line would have cost, for the bill's Rate.
  const freePrices = await priceLists.unitPrices(tx, user.company_id, shopId, free.map(l => l.sub_item_id).filter(Boolean),
    co.price_list_id ?? 0);
  const all = [...s.lines.filter(l => !l.free), ...free.map((l, i) => ({
    ...l, list_price: freePrices.get(l.sub_item_id) ?? null, qty_per_box: freeCats[i].qpb,
    tax_rate: co.gst_enabled ? freeCats[i].tax_rate : null, hsn_code: freeCats[i].hsn_code, inclusive: freeCats[i].price_inclusive_tax,
  }))];
  return {
    lines: all, cats: [...cats, ...freeCats], orderDiscount: s.order, schemes: s.applied,
    priced: priceOrder(all, { gst: co.gst_enabled, ...s.order }), gst: co.gst_enabled, priceListId: co.price_list_id,
  };
}

// Writes a priced order and its lines; returns the order id. o: { employeeId,
// shopId, orderDate, clientOrderId, notes, lines, cats, priced, orderDiscount,
// delivered, source, priceListId, deliveryDate }.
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
    .input('list', sql.Int, o.priceListId ?? null).input('dd', sql.Date, o.deliveryDate ?? null)
    .query(`INSERT INTO order_book.orders (employee_id, shop_id, order_date, total_price, company_id, is_delivered,
              delivered_on, client_order_id, created_at, subtotal, discount_amount, tax_amount, notes,
              order_discount_pct, order_discount_amount, source, price_list_id, delivery_date)
            OUTPUT inserted.order_id
            VALUES (@emp, @shop, @date, @total, @cid, @delivered, CASE WHEN @delivered = 1 THEN @now END,
              @co, @now, @subtotal, @disc, @tax, @notes, @odpct, @odamt, @source, @list, @dd)`);
  const id = r.recordset[0].order_id;
  await insertRows(tx, 'order_book.order_items', ORDER_ITEM_COLUMNS, o.lines.map((l, i) => {
    const p = o.priced.lines[i];
    const cat = o.cats[i];
    return [id, l.product_id, l.sub_item_id, l.quantity, l.price, toRupees(p.total), cat.product_name, cat.measuring_unit,
      cat.available_unit, l.loose_qty || 0, l.qty_per_box, l.list_price, l.discount_pct || 0, l.discount_amount || 0,
      toRupees(p.line_discount + p.order_discount), l.tax_rate, l.hsn_code, toRupees(p.taxable), toRupees(p.tax),
      l.scheme_id ?? null];
  }));
  return id;
}

const ORDER_ITEM_COLUMNS = [
  ['order_id', sql.Int], ['product_id', sql.Int], ['sub_item_id', sql.Int], ['quantity', sql.Int],
  ['price', sql.Decimal(10, 2)], ['total_price', sql.Decimal(10, 2)], ['product_name', sql.NVarChar(100)],
  ['measuring_unit', sql.NVarChar(50)], ['available_unit', sql.Decimal(10, 2)], ['loose_qty', sql.Int],
  ['qty_per_box', sql.Int], ['list_price', sql.Decimal(10, 2)], ['discount_pct', sql.Decimal(5, 2)],
  ['line_discount_amount', sql.Decimal(12, 2)], ['discount_amount', sql.Decimal(12, 2)], ['tax_rate', sql.Decimal(5, 2)],
  ['hsn_code', sql.NVarChar(8)], ['taxable_amount', sql.Decimal(12, 2)], ['tax_amount', sql.Decimal(12, 2)],
  ['scheme_id', sql.Int],
];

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
      const { lines, cats, priced, orderDiscount, priceListId } = await priceLines(tx, user, b.shop_id, b.items,
        await catalogueFor(tx, user.company_id, b.items), b, {
          date: clientTimeIst(b.order_date).toISOString().slice(0, 10), priceListId: b.price_list_id,
        });
      const id = await insertOrder(tx, user, {
        employeeId, shopId: b.shop_id, orderDate: b.order_date, clientOrderId: b.client_order_id,
        notes: b.notes, lines, cats, priced, orderDiscount, source, priceListId, deliveryDate: b.delivery_date,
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

// Paid with the order or at delivery (receipts naming it; migration 035).
const PAID_APPLY = `OUTER APPLY (SELECT SUM(r.total) AS paid FROM order_book.shop_receipts r
               WHERE r.company_id = o.company_id AND r.client_order_id = o.client_order_id AND r.status = 'active') pay`;

// One row per order line (the columns order_details_vw exposed), with
// snapshot labels preferred over the live catalogue.
const LINES_SQL = `
  SELECT o.order_id, o.order_date, o.shop_id, s.shop_name, o.total_price AS order_total_price, o.employee_id,
         e.emp_name, o.company_id, s.address, s.owner_name, s.mobile_no, s.type, rg.region_name,
         o.is_delivered, o.delivered_on, o.client_order_id,
         o.subtotal, o.discount_amount AS order_discount_amount, o.tax_amount AS order_tax_amount, o.notes,
         o.cancelled_at, o.cancel_reason, o.invoice_id, o.source, o.approval_status, o.approval_reason, o.price_list_id,
         o.order_discount_pct, o.order_discount_amount AS order_discount_entered,
         CONVERT(char(10), o.delivery_date, 23) AS delivery_date,
         oi.order_item_id, oi.product_id, COALESCE(oi.product_name, p.product_name) AS product_name, p.product_type,
         oi.sub_item_id, oi.quantity, oi.price AS product_price, oi.total_price AS item_total_price,
         COALESCE(oi.measuring_unit, ps.measuring_unit) AS measuring_unit, COALESCE(oi.available_unit, ps.available_unit) AS available_unit,
         oi.loose_qty, oi.qty_per_box, oi.list_price, oi.discount_pct, oi.line_discount_amount, oi.discount_amount, oi.tax_rate, oi.hsn_code,
         oi.taxable_amount, oi.tax_amount, oi.scheme_id, ISNULL(pay.paid, 0) AS paid_amount, iv.total AS invoice_total
  FROM order_book.orders o
  JOIN order_book.order_items oi ON oi.order_id = o.order_id
  ${PAID_APPLY}
  -- What is owed once invoiced: the invoice's total (round-off, short supply, charges).
  LEFT JOIN order_book.invoices iv ON iv.invoice_id = o.invoice_id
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
        source: r.source, approval_status: r.approval_status, approval_reason: r.approval_reason, price_list_id: r.price_list_id,
        delivery_date: r.delivery_date,
        // As entered (a % or ₹), so the app can invoice the order as booked.
        discount_pct: Number(r.order_discount_pct ?? 0), discount_amount: Number(r.order_discount_entered ?? 0),
        paid_amount: Number(r.paid_amount), invoice_total: r.invoice_total == null ? null : Number(r.invoice_total), items: [],
      });
    }
    orders.get(r.order_id).items.push({
      order_item_id: r.order_item_id, product_id: r.product_id, product_name: r.product_name, product_type: r.product_type,
      sub_item_id: r.sub_item_id, quantity: r.quantity, price: r.product_price, total_price: r.item_total_price,
      measuring_unit: r.measuring_unit, available_unit: r.available_unit,
      loose_qty: r.loose_qty, qty_per_box: r.qty_per_box, list_price: r.list_price, discount_pct: r.discount_pct,
      discount_amount: Number(r.line_discount_amount ?? 0), discount_total: r.discount_amount, tax_rate: r.tax_rate, hsn_code: r.hsn_code,
      taxable_amount: r.taxable_amount, tax_amount: r.tax_amount, scheme_id: r.scheme_id,
    });
  }
  return [...orders.values()];
}

// The admin's list, newest first. q: { delivered (0|1), stage (open: to
// deliver; credit: delivered, not paid in full; completed: delivered, paid in
// full; cancelled orders are in none), from, to (YYYY-MM-DD), region (name),
// type (shop type), status ('pending_approval'), search,
// limit, offset }. A page is `limit` orders with all their lines; no limit:
// every order (apps from before paging). RECOMPILE: see invoices.list.
// ponytail: offset paging, the app dedupes by id; keyset paging if rows shifting a page bites.
async function listCompany(companyId, q = {}) {
  const pool = await getPool();
  const search = q.search ?? null;
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .input('delivered', sql.Bit, q.delivered ?? null).input('stage', sql.NVarChar(10), q.stage ?? null)
    .input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .input('region', sql.NVarChar(100), q.region ?? null).input('type', sql.Int, q.type ?? null)
    .input('pending', sql.Bit, q.status === 'pending_approval' ? 1 : null)
    .input('q', sql.NVarChar(210), contains(search))
    .input('qid', sql.Int, /^\d{1,9}$/.test(search ?? '') ? Number(search) : null)
    .input('off', sql.Int, q.offset ?? 0).input('lim', sql.Int, q.limit ?? 2147483647)
    .query(`WITH page AS (
              SELECT o.order_id FROM order_book.orders o
              LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
              LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
              LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
              LEFT JOIN order_book.invoices iv ON iv.invoice_id = o.invoice_id
              ${PAID_APPLY}
              WHERE o.company_id = @cid
                AND EXISTS (SELECT 1 FROM order_book.order_items x WHERE x.order_id = o.order_id)
                AND (@delivered IS NULL OR ISNULL(o.is_delivered, 0) = @delivered)
                -- Owed: the invoice's total once invoiced (as group() and the app's payable).
                AND (@stage IS NULL OR (o.cancelled_at IS NULL AND @stage = CASE
                     WHEN ISNULL(o.is_delivered, 0) = 0 THEN 'open'
                     WHEN ISNULL(pay.paid, 0) >= COALESCE(iv.total, o.total_price) THEN 'completed' ELSE 'credit' END))
                AND (@from IS NULL OR o.order_date >= @from) AND (@to IS NULL OR o.order_date < DATEADD(day, 1, @to))
                AND (@region IS NULL OR rg.region_name = @region) AND (@type IS NULL OR s.type = @type)
                AND (@pending IS NULL OR (o.approval_status = 'pending' AND o.cancelled_at IS NULL
                     AND ISNULL(o.is_delivered, 0) = 0 AND o.invoice_id IS NULL))
                AND (@q IS NULL OR o.order_id = @qid OR s.shop_name LIKE @q OR e.emp_name LIKE @q
                     OR rg.region_name LIKE @q OR s.address LIKE @q
                     OR EXISTS (SELECT 1 FROM order_book.order_items x LEFT JOIN dbo.products p ON p.product_id = x.product_id
                                WHERE x.order_id = o.order_id AND COALESCE(x.product_name, p.product_name) LIKE @q))
              ORDER BY o.order_date DESC, o.order_id DESC
              OFFSET @off ROWS FETCH NEXT @lim ROWS ONLY)
            ${LINES_SQL} WHERE o.order_id IN (SELECT order_id FROM page)
            ORDER BY o.order_date DESC, o.order_id DESC, oi.order_item_id
            OPTION (RECOMPILE)`);
  return group(r.recordset);
}

// The employee's orders in the current (India) calendar month, plus older
// ones still open (booked, e.g. items held for the next visit).
async function listMine(user) {
  const now = nowIst();
  const monthStart = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
  const pool = await getPool();
  const r = await pool.request().input('emp', sql.Int, user.id).input('cid', sql.NVarChar(30), user.company_id)
    .input('from', sql.DateTime, monthStart)
    .query(`${LINES_SQL} WHERE o.employee_id = @emp AND o.company_id = @cid
              AND (o.order_date >= @from OR (o.cancelled_at IS NULL AND ISNULL(o.is_delivered, 0) = 0 AND o.invoice_id IS NULL))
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

// A future order's delivery day ('YYYY-MM-DD', or null for none). Admins any
// order; employees their own; only while it is open (as cancel).
async function reschedule(user, orderId, deliveryDate) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, orderId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null).input('dd', sql.Date, deliveryDate)
    .query(`UPDATE order_book.orders SET delivery_date = @dd
            OUTPUT inserted.order_id
            WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp)
              AND cancelled_at IS NULL AND ISNULL(is_delivered, 0) = 0 AND invoice_id IS NULL;
            SELECT cancelled_at, is_delivered, invoice_id FROM order_book.orders
            WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp);`);
  if (!r.recordsets[0].length) {
    const cur = r.recordsets[1][0];
    if (!cur) throw notFound('Order not found');
    const why = cur.cancelled_at ? 'It is cancelled.' : cur.is_delivered === 1 ? 'It is delivered.' : 'It is invoiced.';
    throw conflict(`This order's delivery date can't be changed. ${why}`, 'ORDER_NOT_OPEN');
  }
  await audit(user, 'order.reschedule', { entityId: orderId, newValues: { delivery_date: deliveryDate } });
}

// Open orders due today (IST) or later, a row per day: { delivery_date,
// orders, shops (names, comma-separated) }. Admins: the company; employees:
// their own. The phone schedules its 9 am reminders from it.
async function deliveryDays(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .input('today', sql.Date, nowIst().toISOString().slice(0, 10))
    .query(`SELECT CONVERT(char(10), o.delivery_date, 23) AS delivery_date, COUNT(*) AS orders,
              STRING_AGG(CAST(ISNULL(s.shop_name, N'') AS NVARCHAR(MAX)), N', ') AS shops
            FROM order_book.orders o LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
            WHERE o.company_id = @cid AND (@emp IS NULL OR o.employee_id = @emp) AND o.delivery_date >= @today
              AND o.cancelled_at IS NULL AND ISNULL(o.is_delivered, 0) = 0
            GROUP BY o.delivery_date ORDER BY o.delivery_date`);
  return r.recordset;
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

module.exports = {
  create, listCompany, listMine, markDelivered, cancel, reschedule, deliveryDays, decide, catalogueFor, priceLines, insertOrder, findByClientId,
};
