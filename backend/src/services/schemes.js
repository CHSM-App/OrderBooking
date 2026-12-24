// Trade schemes (FEATURE_PLAN.md Phase 9; migration 032). The admin keeps
// them; lib/schemes.js applies them wherever lines are priced
// (orders.priceLines), and the app gets the live ones for its preview.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { assertOwned } = require('./scope');

const COLS = `scheme_id, name, kind, product_id, sub_item_id, buy_qty, free_sub_item_id, free_qty, slabs, amount,
  region_id, outlet_type, starts_on, ends_on, is_active`;

const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d ?? null);
const shape = r => ({
  ...r, slabs: r.slabs ? JSON.parse(r.slabs) : null, amount: r.amount == null ? null : Number(r.amount),
  starts_on: iso(r.starts_on), ends_on: iso(r.ends_on),
});

// Every scheme (admin), newest first, with the product and unit names.
async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT s.*, p.product_name, ps.measuring_unit, ps.available_unit, fp.product_name AS free_product_name,
           fs.measuring_unit AS free_measuring_unit, fs.available_unit AS free_available_unit, rg.region_name
    FROM (SELECT ${COLS}, company_id FROM order_book.schemes) s
    LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = s.sub_item_id
    LEFT JOIN dbo.products p ON p.product_id = COALESCE(s.product_id, ps.product_id)
    LEFT JOIN dbo.product_subitems fs ON fs.sub_item_id = s.free_sub_item_id
    LEFT JOIN dbo.products fp ON fp.product_id = fs.product_id
    LEFT JOIN dbo.region rg ON rg.region_id = s.region_id
    WHERE s.company_id = @cid ORDER BY s.scheme_id DESC`);
  return r.recordset.map(({ company_id: _cid, ...row }) => shape(row));
}

// The active schemes not yet ended (the app caches these; dates and scope
// are checked by lib/schemes.js), plus the free units' product and box size.
async function active(requester, companyId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT ${COLS} FROM order_book.schemes
    WHERE company_id = @cid AND is_active = 1 AND (ends_on IS NULL OR ends_on >= CAST(DATEADD(MINUTE, 330, SYSUTCDATETIME()) AS DATE))`);
  const schemes = r.recordset.map(shape);
  const ids = [...new Set(schemes.map(s => s.free_sub_item_id).filter(Boolean))];
  const units = [];
  if (ids.length) {
    const req = requester.request();
    const names = ids.map((id, i) => { req.input(`u${i}`, sql.Int, id); return `@u${i}`; });
    const u = await req.query(`
      SELECT ps.sub_item_id, ps.product_id, COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box
      FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
      WHERE ps.sub_item_id IN (${names.join(',')})`);
    units.push(...u.recordset);
  }
  return { schemes, units };
}

// What lib/schemes.js needs to price an order for this shop.
async function forShop(requester, companyId, shopId) {
  const s = (await requester.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), companyId)
    .query('SELECT region_id, type FROM dbo.shop_details WHERE shop_id = @id AND company_id = @cid')).recordset[0];
  const { schemes, units } = await active(requester, companyId);
  return {
    schemes,
    shop: { region_id: s?.region_id ?? null, outlet_type: s?.type ?? null },
    units: new Map(units.map(u => [u.sub_item_id, { product_id: u.product_id, qty_per_box: u.qty_per_box }])),
  };
}

async function assertUnit(tx, companyId, subItemId, label) {
  const r = await tx.request().input('id', sql.Int, subItemId).input('cid', sql.NVarChar(30), companyId).query(`
    SELECT 1 AS ok FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
    WHERE ps.sub_item_id = @id AND p.company_id = @cid`);
  if (!r.recordset.length) throw notFound(`${label} not found`);
}

// b: validated by the route. scheme_id: update that one, else a new one.
async function save(user, b) {
  const id = await withTransaction(async tx => {
    if (b.product_id) await assertOwned(tx, 'product', b.product_id, user.company_id, 'product');
    if (b.sub_item_id) await assertUnit(tx, user.company_id, b.sub_item_id, 'Product unit');
    if (b.free_sub_item_id) await assertUnit(tx, user.company_id, b.free_sub_item_id, 'Free unit');
    if (b.region_id) await assertOwned(tx, 'region', b.region_id, user.company_id, 'region');
    const req = tx.request().input('cid', sql.NVarChar(30), user.company_id).input('name', sql.NVarChar(80), b.name)
      .input('kind', sql.NVarChar(10), b.kind).input('pid', sql.Int, b.product_id).input('sid', sql.Int, b.sub_item_id)
      .input('buy', sql.Int, b.buy_qty).input('fsid', sql.Int, b.free_sub_item_id).input('fqty', sql.Int, b.free_qty)
      .input('slabs', sql.NVarChar(400), b.slabs ? JSON.stringify(b.slabs) : null).input('amount', sql.Decimal(10, 2), b.amount)
      .input('region', sql.Int, b.region_id).input('type', sql.TinyInt, b.outlet_type)
      .input('from', sql.Date, b.starts_on).input('to', sql.Date, b.ends_on).input('active', sql.Bit, b.is_active !== false);
    if (b.scheme_id) {
      const r = await req.input('id', sql.Int, b.scheme_id).query(`
        UPDATE order_book.schemes SET name = @name, kind = @kind, product_id = @pid, sub_item_id = @sid, buy_qty = @buy,
          free_sub_item_id = @fsid, free_qty = @fqty, slabs = @slabs, amount = @amount, region_id = @region,
          outlet_type = @type, starts_on = @from, ends_on = @to, is_active = @active
        WHERE scheme_id = @id AND company_id = @cid`);
      if (r.rowsAffected[0] !== 1) throw notFound('Scheme not found');
      return b.scheme_id;
    }
    const r = await req.query(`
      INSERT INTO order_book.schemes (company_id, name, kind, product_id, sub_item_id, buy_qty, free_sub_item_id, free_qty,
        slabs, amount, region_id, outlet_type, starts_on, ends_on, is_active)
      OUTPUT inserted.scheme_id
      VALUES (@cid, @name, @kind, @pid, @sid, @buy, @fsid, @fqty, @slabs, @amount, @region, @type, @from, @to, @active)`);
    return r.recordset[0].scheme_id;
  });
  await audit(user, 'scheme.save', { entityId: id, label: b.name });
  return id;
}

// Old orders keep their scheme_id, so a scheme is switched off, not deleted.
async function remove(user, id) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
    .query('UPDATE order_book.schemes SET is_active = 0 OUTPUT inserted.name WHERE scheme_id = @id AND company_id = @cid');
  if (!r.recordset.length) throw notFound('Scheme not found');
  await audit(user, 'scheme.delete', { entityId: id, label: r.recordset[0].name });
}

// Shape rules the CHECK constraints also hold, with readable messages.
function check(b) {
  const slabs = Array.isArray(b.slabs) ? b.slabs : null;
  const need = (ok, msg) => { if (!ok) throw badRequest(msg); };
  if (b.kind === 'free') {
    need(b.sub_item_id, 'A free-goods scheme needs the unit bought (sub_item_id).');
    need(b.buy_qty > 0 && b.free_qty > 0, 'buy_qty and free_qty must be more than 0.');
  } else {
    need(b.free_sub_item_id == null && b.free_qty == null && b.buy_qty == null, 'buy_qty, free_qty and free_sub_item_id are only for free goods.');
  }
  if (b.kind === 'qty_pct' || b.kind === 'value_pct') {
    need(slabs && slabs.length >= 1 && slabs.length <= 10, 'Give 1 to 10 slabs.');
    for (const s of slabs) need(Number(s.min) > 0 && Number(s.pct) > 0 && Number(s.pct) <= 100, 'Each slab needs a min above 0 and a % from 0 to 100.');
  } else {
    need(slabs == null, 'Slabs are only for % schemes.');
  }
  if (b.kind === 'per_box') need(Number(b.amount) > 0, 'A per-box scheme needs the rupees off each box.');
  else need(b.amount == null, 'amount is only for per-box schemes.');
  if (b.kind === 'value_pct') need(!b.product_id && !b.sub_item_id, 'An order-value scheme is for the whole order, not a product.');
  else need(b.product_id || b.sub_item_id, 'Choose the product or unit.');
  need(!b.ends_on || b.ends_on >= b.starts_on, 'The end date is before the start date.');
}

module.exports = { list, active, forShop, save, remove, check };
