// Tenant ownership checks. Every id that arrives from a client (shop, region,
// employee, product, order) is checked against the caller's company before it
// is read or written — the company itself always comes from the token.
const { sql } = require('../db');
const { notFound } = require('../lib/errors');

// Allowlisted: never build these names from input.
const TABLES = {
  employee: ['dbo.employee_login', 'emp_id'],
  admin: ['dbo.admin_login', 'admin_id'],
  region: ['dbo.region', 'region_id'],
  shop: ['dbo.shop_details', 'shop_id'],
  product: ['dbo.products', 'product_id'],
  order: ['order_book.orders', 'order_id'],
};

// requester: a pool or a transaction (anything with .request()).
// Answers 404 (not 403) for another company's id, so ids cannot be probed.
async function assertOwned(requester, kind, id, companyId, label = kind) {
  const [table, col] = TABLES[kind];
  const r = await requester.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), companyId)
    .query(`SELECT 1 AS ok FROM ${table} WHERE ${col} = @id AND company_id = @cid`);
  if (!r.recordset.length) throw notFound(`${label[0].toUpperCase()}${label.slice(1)} not found`);
}

module.exports = { assertOwned };
