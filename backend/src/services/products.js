// Product catalogue. Replaces sp_product.
// Products are soft-deleted (is_active = 0): the order views join products,
// and the old hard delete made past orders vanish from reports.
const { sql, getPool, withTransaction } = require('../db');
const { notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');

const ACTIVE = 'ISNULL(p.is_active, 1) = 1';

async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT p.product_id, p.product_name, p.product_type, p.created_by, p.quantity_per_box,
           ps.sub_item_id, ps.measuring_unit, ps.available_unit, ps.price
    FROM dbo.products p LEFT JOIN dbo.product_subitems ps ON ps.product_id = p.product_id
    WHERE p.company_id = @cid AND ${ACTIVE}
    ORDER BY p.product_id DESC, ps.sub_item_id`);
  const products = new Map();
  for (const row of r.recordset) {
    if (!products.has(row.product_id)) {
      products.set(row.product_id, {
        product_id: row.product_id, product_name: row.product_name, product_type: row.product_type,
        created_by: row.created_by, quantity_per_box: row.quantity_per_box, subtypes: [],
      });
    }
    if (row.sub_item_id != null) {
      products.get(row.product_id).subtypes.push({
        sub_item_id: row.sub_item_id, measuring_unit: row.measuring_unit, available_unit: row.available_unit, price: row.price,
      });
    }
  }
  return [...products.values()];
}

async function details(companyId, productId) {
  const pool = await getPool();
  const p = await pool.request().input('id', sql.Int, productId).input('cid', sql.NVarChar(30), companyId).query(`
    SELECT product_id, product_name, product_type, created_by, created_at, is_active, company_id, quantity_per_box
    FROM dbo.products p WHERE product_id = @id AND company_id = @cid AND ${ACTIVE}`);
  if (!p.recordset[0]) throw notFound('Product not found');
  const s = await pool.request().input('id', sql.Int, productId)
    .query('SELECT * FROM dbo.product_subitems WHERE product_id = @id ORDER BY sub_item_id');
  return { product: p.recordset[0], subitems: s.recordset };
}

// Insert, or update when product_id is given; subtypes are added (existing
// identical ones skipped), never removed here.
async function save(user, b) {
  const productId = await withTransaction(async tx => {
    let id = b.product_id;
    if (id) {
      const r = await tx.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
        .input('name', sql.NVarChar(100), b.product_name).input('qpb', sql.Int, b.quantity_per_box)
        .query(`UPDATE dbo.products SET product_name = @name, quantity_per_box = @qpb
                WHERE product_id = @id AND company_id = @cid AND ISNULL(is_active, 1) = 1`);
      if (r.rowsAffected[0] !== 1) throw notFound('Product not found');
    } else {
      const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id)
        .input('name', sql.NVarChar(100), b.product_name).input('qpb', sql.Int, b.quantity_per_box)
        .input('by', sql.Int, user.id).input('now', sql.DateTime, nowIst())
        .query(`INSERT INTO dbo.products (product_name, created_by, created_at, company_id, quantity_per_box, is_active)
                OUTPUT inserted.product_id VALUES (@name, @by, @now, @cid, @qpb, 1)`);
      id = r.recordset[0].product_id;
    }
    for (const s of b.subtypes) {
      await tx.request().input('pid', sql.Int, id)
        .input('mu', sql.NVarChar(50), s.measuring_unit).input('au', sql.Decimal(10, 2), s.available_unit)
        .input('price', sql.Decimal(10, 2), s.price).input('qpb', sql.Int, s.quantity_per_box)
        .input('now', sql.DateTime, nowIst())
        .query(`IF NOT EXISTS (SELECT 1 FROM dbo.product_subitems
                               WHERE product_id = @pid AND measuring_unit = @mu AND available_unit = @au
                                 AND ISNULL(quantity_per_box, -1) = ISNULL(@qpb, -1))
                INSERT INTO dbo.product_subitems (product_id, measuring_unit, available_unit, price, quantity_per_box, created_at)
                VALUES (@pid, @mu, @au, @price, @qpb, @now)`);
    }
    return id;
  });
  await audit(user, 'product.save', { entityId: productId, label: b.product_name });
  return productId;
}

// Deletes subtypes; a product left with none is deactivated (as before, but
// soft). Order lines keep their snapshot (migration 007).
async function deleteSubtypes(user, ids) {
  let lastProductId = null;
  await withTransaction(async tx => {
    for (const subId of ids) {
      const r = await tx.request().input('sid', sql.Int, subId).input('cid', sql.NVarChar(30), user.company_id).query(`
        SELECT ps.product_id FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
        WHERE ps.sub_item_id = @sid AND p.company_id = @cid`);
      if (!r.recordset[0]) throw notFound(`Product unit ${subId} not found`);
      lastProductId = r.recordset[0].product_id;
      await tx.request().input('sid', sql.Int, subId).input('pid', sql.Int, lastProductId).query(`
        DELETE FROM dbo.product_subitems WHERE sub_item_id = @sid;
        IF NOT EXISTS (SELECT 1 FROM dbo.product_subitems WHERE product_id = @pid)
            UPDATE dbo.products SET is_active = 0 WHERE product_id = @pid;`);
    }
  });
  await audit(user, 'product.subtype_delete', { entityId: lastProductId, newValues: { sub_item_ids: ids } });
  return lastProductId;
}

// Delivered order lines per region / employee / product.
async function report(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT o.company_id, rg.region_name, e.emp_name, COALESCE(oi.product_name, p.product_name) AS product_name,
           oi.total_price AS item_total_price, c.company_name, o.order_date, s.type, p.quantity_per_box
    FROM order_book.orders o
    JOIN order_book.order_items oi ON oi.order_id = o.order_id
    JOIN order_book.company c ON c.company_id = o.company_id
    LEFT JOIN dbo.products p ON p.product_id = oi.product_id
    LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
    LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
    LEFT JOIN dbo.employee_login e ON e.emp_id = o.employee_id
    WHERE o.company_id = @cid AND o.is_delivered = 1 AND COALESCE(oi.product_name, p.product_name) IS NOT NULL
    ORDER BY rg.region_name, e.emp_name, product_name, o.order_date`);
  return r.recordset;
}

module.exports = { list, details, save, deleteSubtypes, report };
