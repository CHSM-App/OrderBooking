// Price lists (migration 018; ported from Billing's routes/price_lists.js).
// A list is an optional % adjustment on every unit's price plus fixed prices
// for chosen units. A shop uses at most one (shop_details.price_list_id).
// The app caches every list (GET) to price orders offline; the server prices
// with unitPrices() when staff may not edit prices.
const { sql, getPool, withTransaction } = require('../db');
const { notFound, conflict, badRequest } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { listPrice } = require('../lib/money');

// [{ price_list_id, name, adjust_pct, items: [{ sub_item_id, price }] }], active only.
async function list(companyId) {
  const pool = await getPool();
  const lists = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT price_list_id, name, adjust_pct FROM order_book.price_lists
    WHERE company_id = @cid AND is_active = 1 ORDER BY name`);
  const items = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT pli.price_list_id, pli.sub_item_id, pli.price
    FROM order_book.price_list_items pli
    JOIN order_book.price_lists pl ON pl.price_list_id = pli.price_list_id
    WHERE pl.company_id = @cid AND pl.is_active = 1`);
  const byList = new Map();
  for (const i of items.recordset) {
    if (!byList.has(i.price_list_id)) byList.set(i.price_list_id, []);
    byList.get(i.price_list_id).push({ sub_item_id: i.sub_item_id, price: i.price });
  }
  return lists.recordset.map(l => ({ ...l, items: byList.get(l.price_list_id) || [] }));
}

// b: { price_list_id?, name, adjust_pct, items: [{ sub_item_id, price }] }. Returns the id.
async function save(user, b) {
  const id = await withTransaction(async tx => {
    const dup = await tx.request().input('cid', sql.NVarChar(30), user.company_id)
      .input('name', sql.NVarChar(60), b.name).input('id', sql.Int, b.price_list_id)
      .query(`SELECT 1 AS x FROM order_book.price_lists
              WHERE company_id = @cid AND is_active = 1 AND name = @name AND (@id IS NULL OR price_list_id <> @id)`);
    if (dup.recordset.length) throw conflict('A price list with this name already exists', 'PRICE_LIST_NAME_TAKEN');

    if (b.items.length) {
      // Every unit must be the company's.
      const req = tx.request().input('cid', sql.NVarChar(30), user.company_id);
      const names = b.items.map((it, i) => { req.input(`s${i}`, sql.Int, it.sub_item_id); return `@s${i}`; });
      const found = await req.query(`
        SELECT COUNT(*) AS n FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
        WHERE p.company_id = @cid AND ps.sub_item_id IN (${names.join(',')})`);
      if (found.recordset[0].n !== b.items.length) throw badRequest('One or more product units were not found');
    }

    let listId = b.price_list_id;
    if (listId) {
      const r = await tx.request().input('id', sql.Int, listId).input('cid', sql.NVarChar(30), user.company_id)
        .input('name', sql.NVarChar(60), b.name).input('adj', sql.Decimal(6, 2), b.adjust_pct)
        .query(`UPDATE order_book.price_lists SET name = @name, adjust_pct = @adj
                WHERE price_list_id = @id AND company_id = @cid AND is_active = 1`);
      if (r.rowsAffected[0] !== 1) throw notFound('Price list not found');
      await tx.request().input('id', sql.Int, listId).query('DELETE FROM order_book.price_list_items WHERE price_list_id = @id');
    } else {
      const r = await tx.request().input('cid', sql.NVarChar(30), user.company_id)
        .input('name', sql.NVarChar(60), b.name).input('adj', sql.Decimal(6, 2), b.adjust_pct)
        .query(`INSERT INTO order_book.price_lists (company_id, name, adjust_pct)
                OUTPUT inserted.price_list_id VALUES (@cid, @name, @adj)`);
      listId = r.recordset[0].price_list_id;
    }
    // 3 parameters a row; SQL Server allows 2100 per request.
    for (let start = 0; start < b.items.length; start += 500) {
      const req = tx.request().input('id', sql.Int, listId);
      const rows = b.items.slice(start, start + 500).map((it, i) => {
        req.input(`s${i}`, sql.Int, it.sub_item_id).input(`p${i}`, sql.Decimal(12, 2), it.price);
        return `(@id, @s${i}, @p${i})`;
      });
      await req.query(`INSERT INTO order_book.price_list_items (price_list_id, sub_item_id, price) VALUES ${rows.join(', ')}`);
    }
    return listId;
  });
  await audit(user, 'price_list.save', { entityId: id, label: b.name, newValues: { adjust_pct: b.adjust_pct, items: b.items.length } });
  return id;
}

// Soft delete; its shops go back to plain unit prices.
async function remove(user, listId) {
  const name = await withTransaction(async tx => {
    const r = await tx.request().input('id', sql.Int, listId).input('cid', sql.NVarChar(30), user.company_id).query(`
      UPDATE order_book.price_lists SET is_active = 0 OUTPUT inserted.name
      WHERE price_list_id = @id AND company_id = @cid AND is_active = 1`);
    if (!r.recordset.length) throw notFound('Price list not found');
    await tx.request().input('id', sql.Int, listId)
      .query('UPDATE dbo.shop_details SET price_list_id = NULL WHERE price_list_id = @id');
    return r.recordset[0].name;
  });
  await audit(user, 'price_list.delete', { entityId: listId, label: name });
}

// Throws unless listId is an active list of the company.
async function assertActive(requester, companyId, listId) {
  const r = await requester.request().input('id', sql.Int, listId).input('cid', sql.NVarChar(30), companyId)
    .query('SELECT 1 AS x FROM order_book.price_lists WHERE price_list_id = @id AND company_id = @cid AND is_active = 1');
  if (!r.recordset.length) throw notFound('Price list not found');
}

// The price of each unit for a shop: Map(sub_item_id -> rupees | null).
// listId: the list to use instead of the shop's (0: unit prices).
async function unitPrices(requester, companyId, shopId, subItemIds, listId = null) {
  if (!subItemIds.length) return new Map();
  const req = requester.request().input('cid', sql.NVarChar(30), companyId).input('shop', sql.Int, shopId)
    .input('list', sql.Int, listId);
  const names = subItemIds.map((id, i) => { req.input(`u${i}`, sql.Int, id); return `@u${i}`; });
  const r = await req.query(`
    SELECT ps.sub_item_id, ps.price, pl.adjust_pct, pli.price AS fixed_price
    FROM dbo.product_subitems ps
    JOIN dbo.products p ON p.product_id = ps.product_id AND p.company_id = @cid
    LEFT JOIN dbo.shop_details s ON s.shop_id = @shop AND s.company_id = @cid
    LEFT JOIN order_book.price_lists pl ON pl.price_list_id = COALESCE(@list, s.price_list_id)
      AND pl.company_id = @cid AND pl.is_active = 1
    LEFT JOIN order_book.price_list_items pli ON pli.price_list_id = pl.price_list_id AND pli.sub_item_id = ps.sub_item_id
    WHERE ps.sub_item_id IN (${names.join(',')})`);
  return new Map(r.recordset.map(u => [u.sub_item_id, listPrice(u.price, u.adjust_pct, u.fixed_price)]));
}

module.exports = { list, save, remove, assertActive, unitPrices };
