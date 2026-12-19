// Shop visits / location points (dbo.employee_location). Replaces sp_employee_location
// and the route grouping that lived in routes/users.js.
const { sql, getPool } = require('../db');
const { clientTimeIst } = require('../lib/dates');
const { assertOwned } = require('./scope');

// Idempotent on (employee, client_visit_id): an offline retry returns the
// first row's id instead of recording the visit twice.
async function add(user, b) {
  const pool = await getPool();
  if (b.shop_id) await assertOwned(pool, 'shop', b.shop_id, user.company_id, 'shop');
  if (b.client_visit_id) {
    const existing = await pool.request().input('emp', sql.Int, user.id).input('cv', sql.NVarChar(64), b.client_visit_id)
      .query('SELECT location_id FROM dbo.employee_location WHERE emp_id = @emp AND client_visit_id = @cv');
    if (existing.recordset[0]) return { locationId: existing.recordset[0].location_id, created: false };
  }
  try {
    const r = await pool.request()
      .input('lat', sql.Decimal(10, 6), b.lat).input('lng', sql.Decimal(10, 6), b.lng)
      .input('pin', sql.DateTime2, clientTimeIst(b.punch_in))
      .input('pout', sql.DateTime, b.punch_out ? clientTimeIst(b.punch_out) : null)
      .input('emp', sql.Int, user.id).input('acc', sql.Decimal(6, 2), b.accuracy)
      .input('shop', sql.Int, b.shop_id).input('cv', sql.NVarChar(64), b.client_visit_id)
      .query(`INSERT INTO dbo.employee_location (latitude, longitude, punchIn, punchOut, emp_id, accuracy, shop_id, client_visit_id)
              OUTPUT inserted.location_id VALUES (@lat, @lng, @pin, @pout, @emp, @acc, @shop, @cv)`);
    return { locationId: r.recordset[0].location_id, created: true };
  } catch (err) {
    // Lost a race with a concurrent retry of the same visit.
    if ((err.number === 2627 || err.number === 2601) && b.client_visit_id) return add(user, b);
    throw err;
  }
}

// FOR JSON (what the procedure used) printed datetimes without a zone; keep
// that format so the app parses them as local time exactly as before.
const plainIso = d => (d ? d.toISOString().slice(0, -1) : null);
const pair = (a, b) => (a == null || b == null ? null : `${a},${b}`);

// Each finished check-in with its route and the shops visited during it.
async function routesWithShops(companyId, empId) {
  const pool = await getPool();
  await assertOwned(pool, 'employee', empId, companyId, 'employee');
  const days = await pool.request().input('emp', sql.Int, empId).query(`
    SELECT polyline, emp_id, total_distance_km, checkin_latitude, checkin_longitude,
           checkout_latitude, checkout_longitude, checkIn, checkOut
    FROM dbo.employee_checkin WHERE emp_id = @emp AND checkOut IS NOT NULL ORDER BY checkIn`);
  const stops = await pool.request().input('emp', sql.Int, empId).query(`
    SELECT s.shop_name, s.address, s.owner_name, s.mobile_no, l.latitude, l.longitude, l.punchIn, l.punchOut
    FROM dbo.employee_location l JOIN dbo.shop_details s ON s.shop_id = l.shop_id
    WHERE l.emp_id = @emp ORDER BY l.punchIn`);
  return days.recordset.map(d => ({
    polyline: d.polyline,
    emp_id: d.emp_id,
    total_distance_km: d.total_distance_km,
    checkIn: pair(d.checkin_latitude, d.checkin_longitude),
    checkout: pair(d.checkout_latitude, d.checkout_longitude),
    checkInDate: plainIso(d.checkIn),
    checkOutDate: plainIso(d.checkOut),
    shops: stops.recordset
      .filter(s => s.punchIn >= d.checkIn && s.punchIn <= d.checkOut)
      .map(s => ({ ...s, punchIn: plainIso(s.punchIn), punchOut: plainIso(s.punchOut) })),
  }));
}

// Every visit point with its shop.
async function points(companyId, empId) {
  const pool = await getPool();
  await assertOwned(pool, 'employee', empId, companyId, 'employee');
  const r = await pool.request().input('emp', sql.Int, empId).query(`
    SELECT l.location_id, l.latitude, l.longitude, l.punchIn, l.emp_id, l.accuracy, l.shop_id, l.punchOut,
           s.shop_name, s.owner_name, s.mobile_no, s.address
    FROM dbo.employee_location l JOIN dbo.shop_details s ON s.shop_id = l.shop_id
    WHERE l.emp_id = @emp`);
  return r.recordset;
}

// Visits with the orders placed during them. An order belongs to a visit when
// its order_date equals the visit's punchOut — the app writes both from the
// same timestamp. (Legacy linkage from orders_location_vw; an order_id/visit
// FK would be sturdier, add it when visits and orders are next reworked.)
async function withOrders(companyId, empId) {
  const pool = await getPool();
  await assertOwned(pool, 'employee', empId, companyId, 'employee');
  const r = await pool.request().input('emp', sql.Int, empId).input('cid', sql.NVarChar(30), companyId).query(`
    SELECT l.location_id, l.emp_id AS employee_id, l.shop_id, s.shop_name, l.latitude, l.longitude, l.punchIn, l.punchOut,
           o.order_id, o.order_date, o.total_price AS order_total_price, e.emp_name, s.address, s.owner_name, s.mobile_no,
           oi.order_item_id, oi.product_id, COALESCE(oi.product_name, p.product_name) AS product_name, p.product_type,
           oi.sub_item_id, oi.quantity, oi.price AS product_price, oi.total_price AS item_total_price,
           COALESCE(oi.available_unit, ps.available_unit) AS available_unit
    FROM dbo.employee_location l
    LEFT JOIN dbo.shop_details s ON s.shop_id = l.shop_id
    LEFT JOIN order_book.orders o ON o.employee_id = l.emp_id AND o.order_date = l.punchOut AND o.company_id = @cid
    LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
    LEFT JOIN order_book.order_items oi ON oi.order_id = o.order_id
    LEFT JOIN dbo.products p ON p.product_id = oi.product_id
    LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = oi.sub_item_id
    WHERE l.emp_id = @emp
    ORDER BY l.location_id, o.order_id, oi.order_item_id`);

  const byLocation = new Map();
  for (const row of r.recordset) {
    let loc = byLocation.get(row.location_id);
    if (!loc) {
      loc = {
        location_id: row.location_id, emp_id: row.employee_id, shop_id: row.shop_id, shop_name: row.shop_name,
        latitude: row.latitude, longitude: row.longitude, punchIn: row.punchIn, punchOut: row.punchOut, orders: [],
      };
      byLocation.set(row.location_id, loc);
    }
    if (!row.order_id) continue;
    let order = loc.orders.find(o => o.order_id === row.order_id);
    if (!order) {
      order = {
        order_id: row.order_id, order_date: row.order_date, employee_id: row.employee_id, shop_name: row.shop_name,
        shop_id: row.shop_id, emp_name: row.emp_name, total_price: row.order_total_price, address: row.address,
        owner_name: row.owner_name, mobile_no: row.mobile_no, items: [],
      };
      loc.orders.push(order);
    }
    if (row.order_item_id) {
      order.items.push({
        order_item_id: row.order_item_id, product_id: row.product_id, product_name: row.product_name,
        product_type: row.product_type, sub_item_id: row.sub_item_id, quantity: row.quantity,
        price: row.product_price, total_price: row.item_total_price,
        product_unit: row.available_unit == null ? undefined : String(row.available_unit),
      });
    }
  }
  return [...byLocation.values()];
}

module.exports = { add, routesWithShops, points, withOrders };
