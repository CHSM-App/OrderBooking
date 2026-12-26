// Tenant ownership checks. Every id that arrives from a client (shop, region,
// employee, product, order) is checked against the caller's company before it
// is read or written — the company itself always comes from the token.
const { sql } = require('../db');
const { notFound, forbidden } = require('../lib/errors');

// Allowlisted: never build these names from input.
const TABLES = {
  employee: ['dbo.employee_login', 'emp_id'],
  admin: ['dbo.admin_login', 'admin_id'],
  region: ['dbo.region', 'region_id'],
  shop: ['dbo.shop_details', 'shop_id'],
  product: ['dbo.products', 'product_id'],
  order: ['order_book.orders', 'order_id'],
  price_list: ['order_book.price_lists', 'price_list_id'],
  invoice: ['order_book.invoices', 'invoice_id'],
  staff: ['order_book.staff', 'staff_id'],
};

// requester: a pool or a transaction (anything with .request()).
// Answers 404 (not 403) for another company's id, so ids cannot be probed.
async function assertOwned(requester, kind, id, companyId, label = kind) {
  const [table, col] = TABLES[kind];
  const r = await requester.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), companyId)
    .query(`SELECT 1 AS ok FROM ${table} WHERE ${col} = @id AND company_id = @cid`);
  if (!r.recordset.length) throw notFound(`${label[0].toUpperCase()}${label.slice(1)} not found`);
}

// Field roles work with one kind of outlet: SO (role 2) with shops (type 1),
// ASM (role 3) with distributors/godowns (type 2). Admins with any.
const OUTLET_TYPE_BY_ROLE = { 2: 1, 3: 2 };

// The outlet type this user may touch, or null for no restriction (admins).
const outletTypeFor = user => (user.kind === 'employee' ? OUTLET_TYPE_BY_ROLE[user.role_id] ?? null : null);

function assertOutletType(user, type) {
  const allowed = outletTypeFor(user);
  if (allowed != null && Number(type) !== allowed) {
    throw forbidden(allowed === 1 ? 'Sales Officers work with shops only.' : 'ASMs work with distributors only.');
  }
}

// assertOwned for shops, plus the role's outlet type. Legacy rows with no
// type (NULL) are allowed for everyone rather than becoming unreachable.
async function assertShopFor(requester, user, shopId) {
  const r = await requester.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
    .query('SELECT type FROM dbo.shop_details WHERE shop_id = @id AND company_id = @cid');
  if (!r.recordset.length) throw notFound('Shop not found');
  const { type } = r.recordset[0];
  if (type != null) assertOutletType(user, type);
}

module.exports = { assertOwned, outletTypeFor, assertOutletType, assertShopFor };
