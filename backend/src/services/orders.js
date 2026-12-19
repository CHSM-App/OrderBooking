// Orders. Replaces sp_orders (INSERT_ORDER / INSERT_ORDER_ITEM / getOrders /
// getOrderList / markDelivered). The old route inserted the order and each
// line as separate, untransacted calls and trusted client totals.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { clientTimeIst, nowIst } = require('../lib/dates');
const { lineTotal, orderTotal } = require('../lib/money');
const { assertOwned } = require('./scope');

const isDuplicate = err => err.number === 2627 || err.number === 2601;

async function findByClientId(requester, companyId, clientOrderId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('co', sql.NVarChar(64), clientOrderId)
    .query('SELECT order_id FROM order_book.orders WHERE company_id = @cid AND client_order_id = @co');
  return r.recordset[0] ? r.recordset[0].order_id : null;
}

// Returns { orderId, created }. A repeat with the same client_order_id (the
// app's offline localOrderId) returns the existing order and created=false.
async function create(user, b) {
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
      await assertOwned(tx, 'shop', b.shop_id, user.company_id, 'shop');

      // Catalogue rows for every line, scoped to the company, for validation
      // and the name/unit snapshot.
      const lines = [];
      for (const item of b.items) {
        const r = await tx.request().input('pid', sql.Int, item.product_id).input('sid', sql.Int, item.sub_item_id)
          .input('cid', sql.NVarChar(30), user.company_id).query(`
            SELECT p.product_name, ps.measuring_unit, ps.available_unit, ps.sub_item_id
            FROM dbo.products p
            LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = @sid AND ps.product_id = p.product_id
            WHERE p.product_id = @pid AND p.company_id = @cid`);
        const cat = r.recordset[0];
        if (!cat) throw notFound(`Product ${item.product_id} not found`);
        if (item.sub_item_id && !cat.sub_item_id) throw notFound(`Product unit ${item.sub_item_id} not found`);
        lines.push({ ...item, ...cat, total: lineTotal(item.price, item.quantity) });
      }

      const o = await tx.request()
        .input('emp', sql.Int, employeeId).input('shop', sql.Int, b.shop_id)
        .input('date', sql.DateTime, clientTimeIst(b.order_date))
        .input('total', sql.Decimal(10, 2), orderTotal(lines))
        .input('cid', sql.NVarChar(30), user.company_id).input('co', sql.NVarChar(64), b.client_order_id)
        .input('now', sql.DateTime, nowIst())
        .query(`INSERT INTO order_book.orders (employee_id, shop_id, order_date, total_price, company_id, is_delivered, client_order_id, created_at)
                OUTPUT inserted.order_id VALUES (@emp, @shop, @date, @total, @cid, 0, @co, @now)`);
      const id = o.recordset[0].order_id;
      for (const l of lines) {
        await tx.request().input('oid', sql.Int, id).input('pid', sql.Int, l.product_id).input('sid', sql.Int, l.sub_item_id)
          .input('qty', sql.Int, l.quantity).input('price', sql.Decimal(10, 2), l.price).input('total', sql.Decimal(10, 2), l.total)
          .input('pname', sql.NVarChar(100), l.product_name).input('mu', sql.NVarChar(50), l.measuring_unit)
          .input('au', sql.Decimal(10, 2), l.available_unit)
          .query(`INSERT INTO order_book.order_items (order_id, product_id, sub_item_id, quantity, price, total_price, product_name, measuring_unit, available_unit)
                  VALUES (@oid, @pid, @sid, @qty, @price, @total, @pname, @mu, @au)`);
      }
      return id;
    });
    await audit(user, 'order.create', { entityId: orderId, newValues: { shop_id: b.shop_id, lines: b.items.length } });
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
         oi.order_item_id, oi.product_id, COALESCE(oi.product_name, p.product_name) AS product_name, p.product_type,
         oi.sub_item_id, oi.quantity, oi.price AS product_price, oi.total_price AS item_total_price,
         COALESCE(oi.measuring_unit, ps.measuring_unit) AS measuring_unit
  FROM order_book.orders o
  JOIN order_book.order_items oi ON oi.order_id = o.order_id
  LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
  LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
  LEFT JOIN dbo.products p ON p.product_id = oi.product_id
  LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = oi.sub_item_id`;

function group(rows) {
  const orders = new Map();
  for (const r of rows) {
    if (!orders.has(r.order_id)) {
      orders.set(r.order_id, {
        order_id: r.order_id, order_date: r.order_date, shop_id: r.shop_id, shop_name: r.shop_name,
        employee_id: r.employee_id, emp_name: r.emp_name, total_price: r.order_total_price, company_id: r.company_id,
        address: r.address, owner_name: r.owner_name, mobile_no: r.mobile_no, region_name: r.region_name, type: r.type,
        is_delivered: r.is_delivered, delivered_on: r.delivered_on, localOrderId: r.client_order_id, items: [],
      });
    }
    orders.get(r.order_id).items.push({
      order_item_id: r.order_item_id, product_id: r.product_id, product_name: r.product_name, product_type: r.product_type,
      sub_item_id: r.sub_item_id, quantity: r.quantity, price: r.product_price, total_price: r.item_total_price,
      measuring_unit: r.measuring_unit,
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
    for (const d of deliveries) {
      const r = await tx.request().input('id', sql.Int, d.order_id).input('cid', sql.NVarChar(30), user.company_id)
        .input('emp', sql.Int, user.kind === 'employee' ? user.id : null).input('on', sql.DateTime2, d.delivered_on)
        .query(`UPDATE order_book.orders SET is_delivered = 1, delivered_on = @on
                WHERE order_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp)`);
      if (r.rowsAffected[0] !== 1) throw notFound(`Order ${d.order_id} not found`);
    }
  });
  await audit(user, 'order.deliver', { newValues: { order_ids: deliveries.map(d => d.order_id) } });
}

module.exports = { create, listCompany, listMine, markDelivered };
