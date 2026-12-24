// The shop's own ordering link (FEATURE_PLAN.md Phase 8; Billing Software
// public_store.js and online_orders.js, reshaped for one shop per link).
//
// - The link (/s/<portal_token>) only names the shop. Signing in sends a
//   WhatsApp OTP to the shop's own mobile on record (never a number typed on
//   the page), so only the shop can open it.
// - The session is a typed 'portal' token (lib/tokens.js: its own derived key
//   and a typ claim; the app's verifyAccess rejects it). It carries the link
//   key, so a new link or turning the link off ends every session.
// - Prices always come from the server: the shop's price list, no discounts.
// - A placed order waits in portal_orders. Nothing reaches the books until an
//   admin accepts it, which places a normal order in an SO's name.
const config = require('../config');
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict, forbidden, HttpError } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { notify } = require('../lib/notify');
const { toRupees } = require('../lib/money');
const tokens = require('../lib/tokens');
const auth = require('./auth');
const orders = require('./orders');
const ledger = require('./ledger');
const priceLists = require('./priceLists');
const { receiptToken } = require('./invoices');
const { assertOwned } = require('./scope');

const SESSION_TTL = '4h';
// A shop may keep at most this many orders waiting, so a loop or a prank
// cannot bury the admin's queue (Billing: MAX_PENDING_PER_PHONE).
const MAX_PENDING = 5;
const MAX_LINES = 100;
// An SO (role 2) takes shops (type 1), an ASM (role 3) distributors (type 2).
const ROLE_FOR_TYPE = { 1: 2, 2: 3 };

const urlOf = token => `${config.publicBaseUrl}/s/${token}`;
const masked = mobile => `******${mobile.slice(-4)}`;

// ── The admin's side of the link ────────────────────────────────────────────

async function assertPortalOn(requester, companyId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId)
    .query('SELECT portal_enabled FROM order_book.company WHERE company_id = @cid');
  if (!r.recordset[0]?.portal_enabled) {
    throw forbidden('Turn on "Retailer ordering" in company settings first.', 'PORTAL_OFF');
  }
}

async function link(user, shopId) {
  const pool = await getPool();
  await assertOwned(pool, 'shop', shopId, user.company_id, 'shop');
  const r = await pool.request().input('id', sql.Int, shopId)
    .query('SELECT portal_token, mobile_no FROM dbo.shop_details WHERE shop_id = @id');
  const { portal_token: t, mobile_no: m } = r.recordset[0];
  return { url: t ? urlOf(t) : null, has_mobile: Boolean(auth.normalizeMobile(m)) };
}

// A new key (the old link and its sessions stop working), or none (off).
async function setLink(user, shopId, on) {
  const pool = await getPool();
  await assertOwned(pool, 'shop', shopId, user.company_id, 'shop');
  if (on) await assertPortalOn(pool, user.company_id);
  const token = on ? receiptToken() : null;
  await pool.request().input('id', sql.Int, shopId).input('t', sql.Char(16), token)
    .query('UPDATE dbo.shop_details SET portal_token = @t WHERE shop_id = @id');
  await audit(user, 'portal.link', { entityId: shopId, newValues: { link: on ? 'new' : 'off' } });
  return link(user, shopId);
}

// ── Signing in from the link ────────────────────────────────────────────────

const SHOP_SQL = `
  SELECT s.shop_id, s.shop_name, s.owner_name, s.address, s.mobile_no, s.type, s.region_id, s.portal_token,
         c.company_id, c.company_name, c.phone AS company_phone, c.gst_enabled, c.logo_url
  FROM dbo.shop_details s JOIN order_book.company c ON c.company_id = s.company_id
  WHERE s.active_status = 0 AND c.portal_enabled = 1`;

// The shop behind a link, or null (unknown, shop removed, or the company turned the link off).
async function resolve(token) {
  if (!/^[A-Za-z0-9]{16}$/.test(String(token ?? ''))) return null;
  const pool = await getPool();
  const r = await pool.request().input('t', sql.Char(16), token).query(`${SHOP_SQL} AND s.portal_token = @t`);
  return r.recordset[0] ?? null;
}

async function shopMobile(token) {
  const shop = await resolve(token);
  if (!shop) throw notFound('This link is not active. Ask your supplier for a new one.');
  const mobile = auth.normalizeMobile(shop.mobile_no);
  if (!mobile) throw conflict('This shop has no mobile number on record. Ask your sales officer to add it.', 'SHOP_NO_MOBILE');
  return { shop, mobile };
}

async function sendOtp(token) {
  const { mobile } = await shopMobile(token);
  await auth.sendOtp(mobile);
  return { sent: true, mobile: masked(mobile) };
}

async function verifyOtp(token, otp) {
  const { shop, mobile } = await shopMobile(token);
  await auth.checkOtp(mobile, otp);
  await audit({ kind: 'shop', id: shop.shop_id, company_id: shop.company_id }, 'portal.login', { entityId: shop.shop_id });
  return {
    access_token: tokens.signTyped('portal', { sid: shop.shop_id, cid: shop.company_id, tok: token }, SESSION_TTL),
    expires_in: 4 * 3600,
  };
}

// The signed-in shop for a portal token, or a 401. Checked against the
// database every time: a new link or a removed shop ends the session at once.
async function session(bearer) {
  const ended = () => new HttpError(401, 'Your session has ended. Open the link again.', 'PORTAL_SESSION');
  let p;
  try {
    p = tokens.verifyTyped('portal', bearer);
  } catch {
    throw ended();
  }
  const shop = await resolve(p.tok);
  if (!shop || shop.shop_id !== p.sid || shop.company_id !== p.cid) throw ended();
  return shop;
}

// The actor for audits, and the "user" the shared order code sees: not an
// employee, so prices are whatever this service sets (the list price).
const actorOf = shop => ({ kind: 'shop', id: shop.shop_id, company_id: shop.company_id });

// ── What the signed-in shop sees ────────────────────────────────────────────

const me = shop => ({
  shop_name: shop.shop_name, owner_name: shop.owner_name, address: shop.address,
  company_name: shop.company_name, company_phone: shop.company_phone, gst: Boolean(shop.gst_enabled),
});

// Every active unit with a price for this shop (its price list applied).
// Units without one are hand-priced by the SO and cannot be ordered here.
async function catalogue(shop) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), shop.company_id).query(`
    SELECT p.product_id, p.product_name, p.tax_rate, ps.sub_item_id, ps.measuring_unit, ps.available_unit,
           COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box, ps.mrp
    FROM dbo.products p JOIN dbo.product_subitems ps ON ps.product_id = p.product_id
    WHERE p.company_id = @cid AND ISNULL(p.is_active, 1) = 1
    ORDER BY p.product_name, ps.sub_item_id`);
  const prices = await priceLists.unitPrices(pool, shop.company_id, shop.shop_id, r.recordset.map(u => u.sub_item_id));
  const products = new Map();
  for (const u of r.recordset) {
    const price = prices.get(u.sub_item_id);
    if (price == null) continue;
    if (!products.has(u.product_id)) {
      products.set(u.product_id, {
        product_id: u.product_id, product_name: u.product_name,
        tax_rate: shop.gst_enabled ? u.tax_rate : null, units: [],
      });
    }
    products.get(u.product_id).units.push({
      sub_item_id: u.sub_item_id, measuring_unit: u.measuring_unit, available_unit: u.available_unit,
      qty_per_box: u.qty_per_box, price, mrp: u.mrp,
    });
  }
  return [...products.values()];
}

// items: [{ sub_item_id, quantity, loose_qty }] -> the lines the order code
// takes, each at this shop's list price. Throws for a unit it cannot order.
async function priceFor(requester, shop, items) {
  const subIds = items.map(i => i.sub_item_id);
  const req = requester.request().input('cid', sql.NVarChar(30), shop.company_id);
  const names = subIds.map((id, i) => { req.input(`u${i}`, sql.Int, id); return `@u${i}`; });
  const r = await req.query(`
    SELECT ps.sub_item_id, ps.product_id, p.product_name FROM dbo.product_subitems ps
    JOIN dbo.products p ON p.product_id = ps.product_id
    WHERE p.company_id = @cid AND ISNULL(p.is_active, 1) = 1 AND ps.sub_item_id IN (${names.join(',')})`);
  const units = new Map(r.recordset.map(u => [u.sub_item_id, u]));
  const prices = await priceLists.unitPrices(requester, shop.company_id, shop.shop_id, subIds);
  return items.map((it, i) => {
    const u = units.get(it.sub_item_id);
    if (!u) throw notFound(`items[${i}]: product not found`);
    const price = prices.get(it.sub_item_id);
    if (price == null) throw conflict(`${u.product_name} has no price now. Ask your sales officer.`, 'PRICE_MISSING');
    return { product_id: u.product_id, sub_item_id: it.sub_item_id, quantity: it.quantity, loose_qty: it.loose_qty || 0, price };
  });
}

// Prices lines exactly as an order would be (shared money engine).
async function quote(requester, shop, lines) {
  const user = actorOf(shop);
  const cats = await orders.catalogueFor(requester, shop.company_id, lines);
  return orders.priceLines(requester, user, shop.shop_id, lines, cats, {});
}

// b: { items: [{ sub_item_id, quantity, loose_qty }], notes }, validated by the route.
async function placeOrder(shop, b) {
  if (b.items.length > MAX_LINES) throw badRequest(`At most ${MAX_LINES} lines in one order`);
  const id = await withTransaction(async tx => {
    // The shop row's lock serializes this shop's orders, so the pending cap holds.
    await tx.request().input('id', sql.Int, shop.shop_id)
      .query('SELECT shop_id FROM dbo.shop_details WITH (UPDLOCK, ROWLOCK) WHERE shop_id = @id');
    const waiting = (await tx.request().input('id', sql.Int, shop.shop_id)
      .query(`SELECT COUNT(*) AS n FROM order_book.portal_orders WHERE shop_id = @id AND status = 'pending'`)).recordset[0].n;
    if (waiting >= MAX_PENDING) {
      throw conflict(`You have ${waiting} orders waiting for your supplier. Wait until they are confirmed.`, 'TOO_MANY_PENDING');
    }
    const lines = await priceFor(tx, shop, b.items);
    const { priced } = await quote(tx, shop, lines);
    const r = await tx.request().input('cid', sql.NVarChar(30), shop.company_id).input('shop', sql.Int, shop.shop_id)
      .input('items', sql.NVarChar(sql.MAX), JSON.stringify(lines.map(l => ({
        product_id: l.product_id, sub_item_id: l.sub_item_id, quantity: l.quantity, loose_qty: l.loose_qty,
      }))))
      .input('notes', sql.NVarChar(500), b.notes ?? null).input('total', sql.Decimal(12, 2), toRupees(priced.total))
      .query(`INSERT INTO order_book.portal_orders (company_id, shop_id, items, notes, total)
              OUTPUT inserted.portal_order_id VALUES (@cid, @shop, @items, @notes, @total)`);
    return { portalOrderId: r.recordset[0].portal_order_id, total: toRupees(priced.total) };
  });
  await audit(actorOf(shop), 'portal.order', { entityId: id.portalOrderId, newValues: { lines: b.items.length } });
  await notify({ company_id: shop.company_id, to: 'admin', type: 'portal.order', ref_type: 'portal_order', ref_id: id.portalOrderId,
    title: `Online order from ${shop.shop_name ?? 'a shop'}`, body: `${b.items.length} items · Rs.${id.total.toFixed(2)}` });
  return { portal_order_id: id.portalOrderId, total: id.total };
}

// Portal orders with their lines named (and, once accepted, the order's state).
async function withLines(requester, companyId, rows) {
  const ids = [...new Set(rows.flatMap(r => JSON.parse(r.items).map(l => l.sub_item_id)))];
  const names = new Map();
  if (ids.length) {
    const req = requester.request().input('cid', sql.NVarChar(30), companyId);
    const ps = ids.map((id, i) => { req.input(`u${i}`, sql.Int, id); return `@u${i}`; });
    const r = await req.query(`
      SELECT ps.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit,
             COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box
      FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
      WHERE p.company_id = @cid AND ps.sub_item_id IN (${ps.join(',')})`);
    for (const u of r.recordset) names.set(u.sub_item_id, u);
  }
  // cancelled_at, is_delivered and invoice_id come from the join only for order_status.
  return rows.map(({ items, cancelled_at: cancelled, is_delivered: delivered, invoice_id: invoiced, ...r }) => ({
    ...r,
    order_status: r.order_id == null ? null
      : cancelled ? 'cancelled' : delivered === 1 ? 'delivered' : invoiced ? 'invoiced' : 'booked',
    items: JSON.parse(items).map(l => ({ ...names.get(l.sub_item_id), ...l })),
  }));
}

const PORTAL_SQL = `
  SELECT po.portal_order_id, po.shop_id, po.items, po.notes, po.total, po.status, po.order_id, po.reject_reason,
         po.decided_at, po.created_at, o.cancelled_at, o.is_delivered, o.invoice_id
  FROM order_book.portal_orders po LEFT JOIN order_book.orders o ON o.order_id = po.order_id`;

async function myOrders(shop) {
  const pool = await getPool();
  const r = await pool.request().input('shop', sql.Int, shop.shop_id)
    .query(`SELECT TOP 50 * FROM (${PORTAL_SQL}) x WHERE shop_id = @shop ORDER BY portal_order_id DESC`);
  return withLines(pool, shop.company_id, r.recordset);
}

async function cancelMine(shop, id) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, id).input('shop', sql.Int, shop.shop_id)
    .query(`UPDATE order_book.portal_orders SET status = 'cancelled', decided_at = SYSUTCDATETIME()
            WHERE portal_order_id = @id AND shop_id = @shop AND status = 'pending'`);
  if (r.rowsAffected[0] !== 1) throw conflict('This order is no longer waiting and cannot be cancelled.', 'NOT_PENDING');
}

// The shop's balance, its statement for the last 90 days and recent invoices
// with their public links (/i/:token).
async function account(shop) {
  const pool = await getPool();
  const from = new Date(Date.now() - 90 * 86400000).toISOString().slice(0, 10);
  const st = await ledger.statement(actorOf(shop), shop.shop_id, { from });
  const inv = await pool.request().input('shop', sql.Int, shop.shop_id).input('cid', sql.NVarChar(30), shop.company_id).query(`
    SELECT TOP 30 invoice_no, invoice_date, total, receipt_token FROM order_book.invoices
    WHERE shop_id = @shop AND company_id = @cid AND status = 'active' ORDER BY invoice_id DESC`);
  return {
    balance: st.balance, credit_limit: st.shop.credit_limit, from, opening: st.opening, rows: st.rows,
    invoices: inv.recordset.map(({ receipt_token: t, ...i }) => ({ ...i, url: t ? `${config.publicBaseUrl}/i/${t}` : null })),
  };
}

// ── The admin's queue ───────────────────────────────────────────────────────

// q: { status } (default pending). Each row lists the field staff who can
// take it: active SOs (shops) or ASMs (distributors) of the shop's region.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('st', sql.NVarChar(10), q.status ?? 'pending')
    .query(`SELECT TOP 200 x.*, s.shop_name, s.type, s.region_id, rg.region_name FROM (${PORTAL_SQL} WHERE po.company_id = @cid
              AND (@st = 'all' OR po.status = @st)) x
            JOIN dbo.shop_details s ON s.shop_id = x.shop_id LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
            ORDER BY x.portal_order_id DESC`);
  const staff = (await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT e.emp_id, e.emp_name, e.role_id, e.region_id FROM dbo.employee_login e
    WHERE e.company_id = @cid AND e.active_status = 0 AND e.role_id IN (2, 3)
      AND NOT EXISTS (SELECT 1 FROM dbo.admin_login a WHERE a.field_emp_id = e.emp_id)`)).recordset;
  return (await withLines(pool, user.company_id, r.recordset)).map(o => ({
    ...o,
    staff: staff.filter(e => e.region_id === o.region_id && e.role_id === (ROLE_FOR_TYPE[o.type] ?? 2))
      .map(({ emp_id, emp_name }) => ({ emp_id, emp_name })),
  }));
}

async function pendingRow(requester, companyId, id) {
  const r = await requester.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), companyId).query(`
    SELECT po.*, s.shop_name, s.type, s.region_id FROM order_book.portal_orders po
    JOIN dbo.shop_details s ON s.shop_id = po.shop_id WHERE po.portal_order_id = @id AND po.company_id = @cid`);
  const row = r.recordset[0];
  if (!row) throw notFound('Online order not found');
  // Accepted but the order not written yet (a crash between the two steps): accepting again finishes it.
  if (row.status !== 'pending' && !(row.status === 'accepted' && row.order_id == null)) {
    throw conflict(`This order is already ${row.status}.`, 'NOT_PENDING');
  }
  return row;
}

// The SO or ASM it goes to: the one asked for, else the region's only one.
async function staffFor(pool, user, row, employeeId) {
  const role = ROLE_FOR_TYPE[row.type] ?? 2;
  if (employeeId) {
    const r = await pool.request().input('id', sql.Int, employeeId).input('cid', sql.NVarChar(30), user.company_id)
      .query('SELECT role_id, active_status FROM dbo.employee_login WHERE emp_id = @id AND company_id = @cid');
    const e = r.recordset[0];
    if (!e) throw notFound('Employee not found');
    if (e.active_status !== 0) throw badRequest('This employee is deactivated.');
    if (e.role_id !== role) throw badRequest(role === 2 ? 'Shop orders go to a Sales Officer.' : 'Distributor orders go to an ASM.');
    return employeeId;
  }
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('rg', sql.Int, row.region_id)
    .input('role', sql.Int, role).query(`
      SELECT emp_id FROM dbo.employee_login e WHERE company_id = @cid AND region_id = @rg AND role_id = @role
        AND active_status = 0 AND NOT EXISTS (SELECT 1 FROM dbo.admin_login a WHERE a.field_emp_id = e.emp_id)`);
  if (r.recordset.length !== 1) {
    throw conflict(r.recordset.length ? 'Choose who the order goes to.' : 'No field staff in this shop\'s region. Choose who the order goes to.',
      'CHOOSE_EMPLOYEE');
  }
  return r.recordset[0].emp_id;
}

// Accepting places a normal order (source 'portal') at today's list prices.
// client_order_id 'portal-<id>' makes a retry return the same order.
async function accept(user, id, b) {
  const pool = await getPool();
  const row = await pendingRow(pool, user.company_id, id);
  const employeeId = await staffFor(pool, user, row, b.employee_id);
  const claimed = await pool.request().input('id', sql.Int, id).input('by', sql.Int, user.id).query(`
    UPDATE order_book.portal_orders SET status = 'accepted', decided_by = @by, decided_at = SYSUTCDATETIME()
    WHERE portal_order_id = @id AND (status = 'pending' OR (status = 'accepted' AND order_id IS NULL))`);
  if (claimed.rowsAffected[0] !== 1) throw conflict('This order was just decided by someone else.', 'NOT_PENDING');
  let orderId;
  try {
    const lines = await priceFor(pool, { company_id: user.company_id, shop_id: row.shop_id }, JSON.parse(row.items));
    ({ orderId } = await orders.create(user, {
      shop_id: row.shop_id, employee_id: employeeId, items: lines, notes: row.notes, client_order_id: `portal-${id}`,
    }, { source: 'portal' }));
  } catch (err) {
    await pool.request().input('id', sql.Int, id).query(`
      UPDATE order_book.portal_orders SET status = 'pending', decided_by = NULL, decided_at = NULL
      WHERE portal_order_id = @id AND order_id IS NULL`);
    throw err;
  }
  await pool.request().input('id', sql.Int, id).input('o', sql.Int, orderId)
    .query('UPDATE order_book.portal_orders SET order_id = @o WHERE portal_order_id = @id');
  await audit(user, 'portal.accept', { entityId: id, newValues: { order_id: orderId, employee_id: employeeId } });
  await notify({ company_id: user.company_id, to: { kind: 'employee', id: employeeId }, type: 'order.portal', ref_type: 'order',
    ref_id: orderId, title: `Online order from ${row.shop_name ?? 'a shop'}`, body: 'Placed by the shop and accepted. Deliver it as usual.' });
  return { order_id: orderId, employee_id: employeeId, warnings: await ledger.orderWarnings(user.company_id, orderId) };
}

async function reject(user, id, reason) {
  const pool = await getPool();
  const row = await pendingRow(pool, user.company_id, id);
  if (row.status !== 'pending') throw conflict(`This order is already ${row.status}.`, 'NOT_PENDING');
  const r = await pool.request().input('id', sql.Int, id).input('by', sql.Int, user.id).input('why', sql.NVarChar(200), reason ?? null)
    .query(`UPDATE order_book.portal_orders SET status = 'rejected', decided_by = @by, decided_at = SYSUTCDATETIME(), reject_reason = @why
            WHERE portal_order_id = @id AND status = 'pending'`);
  if (r.rowsAffected[0] !== 1) throw conflict('This order was just decided by someone else.', 'NOT_PENDING');
  await audit(user, 'portal.reject', { entityId: id, label: reason });
}

module.exports = {
  link, setLink, resolve, sendOtp, verifyOtp, session, me, catalogue, placeOrder, myOrders, cancelMine, account,
  list, accept, reject, MAX_PENDING,
};
