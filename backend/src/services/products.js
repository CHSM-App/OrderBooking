// Product catalogue. Replaces sp_product.
// Products are soft-deleted (is_active = 0): the order views join products,
// and the old hard delete made past orders vanish from reports.
const { sql, getPool, withTransaction } = require('../db');
const { notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');

const ACTIVE = 'ISNULL(p.is_active, 1) = 1';

// vanEmpId: a field user. Once their van is loaded (migration 039), the stock
// they see is what is on their van, so the order form's figure and warning
// are about the van. With godown stock off, nobody else sees a figure.
async function list(companyId, vanEmpId = null) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('emp', sql.Int, vanEmpId).query(`
    DECLARE @van BIT = CASE WHEN @emp IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.van_stock_movements
      WHERE company_id = @cid AND employee_id = @emp AND type = 'load') THEN 1 ELSE 0 END;
    DECLARE @godown BIT = (SELECT inventory_enabled FROM order_book.company WHERE company_id = @cid);
    SELECT p.product_id, p.product_name, p.product_type, p.created_by, p.quantity_per_box,
           p.hsn_code, p.tax_rate, p.price_inclusive_tax,
           ps.sub_item_id, ps.measuring_unit, ps.available_unit, ps.price, ps.quantity_per_box AS unit_qpb,
           ps.mrp, ps.barcode, ps.low_stock_threshold,
           CASE WHEN @van = 1 AND (ps.stock_qty IS NOT NULL OR @godown = 0) THEN ISNULL(v.qty, 0)
                WHEN @godown = 1 THEN ps.stock_qty END AS stock_qty
    FROM dbo.products p LEFT JOIN dbo.product_subitems ps ON ps.product_id = p.product_id
    LEFT JOIN (SELECT sub_item_id, SUM(qty) AS qty FROM order_book.van_stock_movements
               WHERE @van = 1 AND company_id = @cid AND employee_id = @emp GROUP BY sub_item_id) v ON v.sub_item_id = ps.sub_item_id
    WHERE p.company_id = @cid AND ${ACTIVE}
    ORDER BY p.product_id DESC, ps.sub_item_id`);
  const products = new Map();
  for (const row of r.recordset) {
    if (!products.has(row.product_id)) {
      products.set(row.product_id, {
        product_id: row.product_id, product_name: row.product_name, product_type: row.product_type,
        created_by: row.created_by, quantity_per_box: row.quantity_per_box,
        hsn_code: row.hsn_code, tax_rate: row.tax_rate, price_inclusive_tax: row.price_inclusive_tax, subtypes: [],
      });
    }
    if (row.sub_item_id != null) {
      products.get(row.product_id).subtypes.push({
        sub_item_id: row.sub_item_id, measuring_unit: row.measuring_unit, available_unit: row.available_unit, price: row.price,
        quantity_per_box: row.unit_qpb, mrp: row.mrp, barcode: row.barcode,
        stock_qty: row.stock_qty, low_stock_threshold: row.low_stock_threshold,
      });
    }
  }
  return [...products.values()];
}

// Columns a save may set. A field left out of the request keeps its value, so
// an older app that doesn't know them can't wipe them (FEATURE_PLAN rule 6).
const PRODUCT_FIELDS = {
  product_name: sql.NVarChar(100), quantity_per_box: sql.Int,
  hsn_code: sql.NVarChar(8), tax_rate: sql.Decimal(5, 2), price_inclusive_tax: sql.Bit,
};
const UNIT_FIELDS = {
  measuring_unit: sql.NVarChar(50), available_unit: sql.Decimal(10, 2), price: sql.Decimal(10, 2),
  quantity_per_box: sql.Int, mrp: sql.Decimal(10, 2), barcode: sql.NVarChar(50), low_stock_threshold: sql.Decimal(12, 3),
};

// "col1 = @col1, ..." for the given keys, with the inputs added to req.
function setClause(req, fields, values) {
  const keys = Object.keys(fields).filter(k => values[k] !== undefined);
  for (const k of keys) req.input(k, fields[k], values[k]);
  return keys.map(k => `${k} = @${k}`).join(', ');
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

// Insert, or update when product_id is given. A unit with sub_item_id is
// updated; one without is added (an identical existing unit is skipped, so a
// retried save doesn't duplicate it). Units are removed only by deleteSubtypes.
async function save(user, b) {
  const productId = await withTransaction(async tx => {
    let id = b.product_id;
    if (id) {
      const req = tx.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id);
      const set = setClause(req, PRODUCT_FIELDS, b);
      const r = await req.query(`UPDATE dbo.products SET ${set}
                WHERE product_id = @id AND company_id = @cid AND ISNULL(is_active, 1) = 1`);
      if (r.rowsAffected[0] !== 1) throw notFound('Product not found');
    } else {
      const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id)
        .input('name', sql.NVarChar(100), b.product_name).input('qpb', sql.Int, b.quantity_per_box)
        .input('hsn', sql.NVarChar(8), b.hsn_code ?? null).input('rate', sql.Decimal(5, 2), b.tax_rate ?? null)
        .input('incl', sql.Bit, b.price_inclusive_tax ?? false)
        .input('by', sql.Int, user.id).input('now', sql.DateTime, nowIst())
        .query(`INSERT INTO dbo.products (product_name, created_by, created_at, company_id, quantity_per_box, is_active,
                  hsn_code, tax_rate, price_inclusive_tax)
                OUTPUT inserted.product_id VALUES (@name, @by, @now, @cid, @qpb, 1, @hsn, @rate, @incl)`);
      id = r.recordset[0].product_id;
    }
    for (const s of b.subtypes) {
      if (s.sub_item_id) {
        const req = tx.request().input('sid', sql.Int, s.sub_item_id).input('pid', sql.Int, id);
        const set = setClause(req, UNIT_FIELDS, s);
        if (!set) continue;
        const r = await req.query(`UPDATE dbo.product_subitems SET ${set} WHERE sub_item_id = @sid AND product_id = @pid`);
        if (r.rowsAffected[0] !== 1) throw notFound(`Product unit ${s.sub_item_id} not found`);
        continue;
      }
      await tx.request().input('pid', sql.Int, id)
        .input('mu', sql.NVarChar(50), s.measuring_unit).input('au', sql.Decimal(10, 2), s.available_unit)
        .input('price', sql.Decimal(10, 2), s.price).input('qpb', sql.Int, s.quantity_per_box)
        .input('mrp', sql.Decimal(10, 2), s.mrp ?? null).input('barcode', sql.NVarChar(50), s.barcode ?? null)
        .input('low', sql.Decimal(12, 3), s.low_stock_threshold ?? null)
        .input('now', sql.DateTime, nowIst())
        .query(`IF NOT EXISTS (SELECT 1 FROM dbo.product_subitems
                               WHERE product_id = @pid AND measuring_unit = @mu AND available_unit = @au
                                 AND ISNULL(quantity_per_box, -1) = ISNULL(@qpb, -1))
                INSERT INTO dbo.product_subitems (product_id, measuring_unit, available_unit, price, quantity_per_box,
                  mrp, barcode, low_stock_threshold, created_at)
                VALUES (@pid, @mu, @au, @price, @qpb, @mrp, @barcode, @low, @now)`);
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
