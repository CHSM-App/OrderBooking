// Van stock (migration 039): what is on each field employee's vehicle.
// Works with van sales on, whether godown stock (inventory_enabled) is on or not.
// - Godown on: part of the company stock. product_subitems.stock_qty stays the
//   total and the godown holds the total less what the vans hold (stock.vanHeld);
//   only units with stock count.
// - Godown off (van stock only): every unit can go on a van, and nothing here
//   touches stock_qty.
// - The admin loads (godown -> van), unloads (van -> godown) and counts a van.
//   A van sale takes off its seller's van, a return at the shop puts back on
//   it, and cancelling either undoes its rows.
// - A van's stock is SUM(qty), so what is left carries into the next day.
// - A van is tracked from its first load; until then its sales don't touch it.
// Functions taking `tx` run inside the document's own transaction.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { assertOwned } = require('./scope');
const stock = require('./stock');

// Rows onto (+) or off (-) one van in one statement: with the godown on, for
// units the company tracks only. base: { type, ref_type, ref_id, date, note }; moves: [{ sub_item_id, qty }].
async function write(tx, user, empId, base, moves) {
  if (!moves.length) return;
  const req = tx.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, empId)
    .input('type', sql.NVarChar(10), base.type).input('rt', sql.NVarChar(15), base.ref_type ?? null)
    .input('rid', sql.Int, base.ref_id ?? null).input('date', sql.Date, base.date ?? stock.todayIst())
    .input('kind', sql.NVarChar(10), user.kind ?? null).input('by', sql.Int, user.id ?? null)
    .input('note', sql.NVarChar(200), base.note ?? null);
  const values = moves.map((m, k) => {
    req.input(`s${k}`, sql.Int, m.sub_item_id).input(`q${k}`, sql.Decimal(12, 3), m.qty);
    return `(@s${k}, @q${k})`;
  });
  await req.query(`
    INSERT INTO order_book.van_stock_movements (company_id, employee_id, sub_item_id, qty, type, ref_type, ref_id,
      movement_date, created_by_kind, created_by_id, note)
    SELECT @cid, @emp, m.sid, m.qty, @type, @rt, @rid, @date, @kind, @by, @note
    FROM (VALUES ${values.join(', ')}) m (sid, qty)
    JOIN dbo.product_subitems ps ON ps.sub_item_id = m.sid
      AND (ps.stock_qty IS NOT NULL OR (SELECT inventory_enabled FROM order_book.company WHERE company_id = @cid) = 0)`);
}

// This employee's van was ever loaded (loads need van sales on).
async function tracking(tx, companyId, empId) {
  const r = await tx.request().input('cid', sql.NVarChar(30), companyId).input('emp', sql.Int, empId).query(`
    SELECT TOP 1 1 AS x FROM order_book.van_stock_movements WHERE company_id = @cid AND employee_id = @emp AND type = 'load'`);
  return r.recordset.length > 0;
}

// Pieces per unit of [lines] ({ sub_item_id, quantity, loose_qty, qty_per_box } or { sub_item_id, units }).
function piecesOf(lines) {
  const n = new Map();
  for (const l of lines) {
    const u = l.units ?? stock.units(l.quantity, l.loose_qty || 0, l.qty_per_box);
    if (l.sub_item_id && u > 0) n.set(l.sub_item_id, (n.get(l.sub_item_id) ?? 0) + u);
  }
  return [...n];
}

// A van sale (the seller is user): its lines leave the van. Never refused,
// like the sale itself: the van may go negative.
async function sell(tx, user, invoiceId, lines, date) {
  if (!(await tracking(tx, user.company_id, user.id))) return;
  await write(tx, user, user.id, { type: 'sale', ref_type: 'invoice', ref_id: invoiceId, date },
    piecesOf(lines).map(([sid, n]) => ({ sub_item_id: sid, qty: -n })));
}

// Goods the field user took back at the shop (restocked lines: { sub_item_id, units }) go onto their van.
async function putBack(tx, user, cnId, lines, date) {
  if (!(await tracking(tx, user.company_id, user.id))) return;
  await write(tx, user, user.id, { type: 'return', ref_type: 'credit_note', ref_id: cnId, date },
    piecesOf(lines).map(([sid, n]) => ({ sub_item_id: sid, qty: n })));
}

// A cancelled van sale or return: one opposite row per van and unit.
async function reverse(tx, user, refType, refId) {
  const rows = (await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('rt', sql.NVarChar(15), refType)
    .input('rid', sql.Int, refId).query(`
      SELECT employee_id, sub_item_id, SUM(qty) AS qty FROM order_book.van_stock_movements
      WHERE company_id = @cid AND ref_type = @rt AND ref_id = @rid
      GROUP BY employee_id, sub_item_id HAVING SUM(qty) <> 0`)).recordset;
  for (const empId of new Set(rows.map(r => r.employee_id))) {
    await write(tx, user, empId, { type: 'cancel', ref_type: refType, ref_id: refId },
      rows.filter(r => r.employee_id === empId).map(r => ({ sub_item_id: r.sub_item_id, qty: -Number(r.qty) })));
  }
}

/**
 * The admin, for any van; a field user, for their own.
 * b: { mode: 'load' | 'unload' | 'count', lines: [{ sub_item_id, qty (pieces) }], note }.
 * load takes from the godown (409 STOCK_SHORT when it has less); unload puts
 * back into it; count sets what is on the van, and the difference also
 * corrects the company stock (goods missing from a van are gone). With the
 * godown off, only the van moves.
 */
async function adjust(user, empId, b) {
  if (user.kind === 'employee' && user.id !== empId) throw notFound('Van not found');
  const ids = [...new Set(b.lines.map(l => l.sub_item_id))];
  if (ids.length !== b.lines.length) throw badRequest('A unit is listed twice');
  await withTransaction(async tx => {
    const sw = await stock.switchesOf(tx, user.company_id);
    if (!sw.van_sales_enabled) {
      throw conflict('Van sales are off for this company. Turn them on in Company settings.', 'VAN_SALES_OFF');
    }
    const godownOn = !!sw.inventory_enabled;
    await assertOwned(tx, 'employee', empId, user.company_id, 'employee');
    const req = tx.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, empId);
    ids.forEach((id, i) => req.input(`s${i}`, sql.Int, id));
    // Locked like a sale locks them, so a parallel invoice or van sale waits.
    const units = new Map((await req.query(`
      SELECT ps.sub_item_id, ps.stock_qty, p.product_name,
             (SELECT SUM(m.qty) FROM order_book.van_stock_movements m
              WHERE m.company_id = @cid AND m.employee_id = @emp AND m.sub_item_id = ps.sub_item_id) AS van
      FROM dbo.product_subitems ps WITH (UPDLOCK) JOIN dbo.products p ON p.product_id = ps.product_id
      WHERE p.company_id = @cid AND ps.sub_item_id IN (${ids.map((_, i) => `@s${i}`).join(', ')})`))
      .recordset.map(u => [u.sub_item_id, { ...u, van: Number(u.van ?? 0) }]));
    for (const l of b.lines) {
      const u = units.get(l.sub_item_id);
      if (!u) throw notFound('Unit not found');
      if (godownOn && u.stock_qty == null) throw badRequest(`${u.product_name}: enter its opening stock first`, 'STOCK_UNTRACKED');
    }

    let moves;
    if (b.mode === 'load' && !godownOn) {
      moves = b.lines.map(l => ({ sub_item_id: l.sub_item_id, qty: l.qty }));
    } else if (b.mode === 'load') {
      const onVans = await stock.vanHeld(tx, user.company_id, ids);
      const godown = sid => Number(units.get(sid).stock_qty) - (onVans.get(sid) ?? 0);
      const shorts = b.lines.filter(l => godown(l.sub_item_id) < l.qty).map(l => ({
        sub_item_id: l.sub_item_id, name: units.get(l.sub_item_id).product_name, available: godown(l.sub_item_id), needed: l.qty,
      }));
      if (shorts.length) {
        throw conflict(`Not enough in the godown: ${shorts.map(s => `${s.name} (${s.available} of ${s.needed})`).join(', ')}`,
          'STOCK_SHORT', shorts);
      }
      moves = b.lines.map(l => ({ sub_item_id: l.sub_item_id, qty: l.qty }));
    } else if (b.mode === 'unload') {
      const short = b.lines.find(l => units.get(l.sub_item_id).van < l.qty);
      if (short) {
        const u = units.get(short.sub_item_id);
        throw badRequest(`${u.product_name}: the van has only ${Math.max(u.van, 0)}`, 'VAN_SHORT');
      }
      moves = b.lines.map(l => ({ sub_item_id: l.sub_item_id, qty: -l.qty }));
    } else {
      moves = b.lines.map(l => ({ sub_item_id: l.sub_item_id, qty: l.qty - units.get(l.sub_item_id).van })).filter(m => m.qty !== 0);
      for (const m of godownOn ? moves : []) {
        await stock.move(tx, user, { sub_item_id: m.sub_item_id, qty: m.qty, type: 'adjust', ref_type: 'van', ref_id: empId,
          note: b.note ?? 'Van count' });
      }
    }
    await write(tx, user, empId, { type: b.mode, note: b.note }, moves);
  });
  await audit(user, 'stock.adjust', { entityId: empId, newValues: { van: empId, mode: b.mode, lines: b.lines.length, note: b.note ?? null } });
}

// GET /api/van-stock: every van ever loaded, with how many units it holds,
// how many it is short of (sold below zero) and when it was last loaded.
async function list(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT b.employee_id, e.emp_name, SUM(CASE WHEN b.qty > 0 THEN 1 ELSE 0 END) AS units,
           SUM(CASE WHEN b.qty < 0 THEN 1 ELSE 0 END) AS short, MAX(b.last_load) AS last_load
    FROM (SELECT employee_id, sub_item_id, SUM(qty) AS qty,
                 MAX(CASE WHEN type = 'load' THEN movement_date ELSE '19000101' END) AS last_load
          FROM order_book.van_stock_movements WHERE company_id = @cid GROUP BY employee_id, sub_item_id) b
    JOIN dbo.employee_login e ON e.emp_id = b.employee_id
    GROUP BY b.employee_id, e.emp_name
    HAVING MAX(b.last_load) > '19000101'
    ORDER BY e.emp_name`);
  return r.recordset.map(v => ({ ...v, last_load: v.last_load.toISOString().slice(0, 10) }));
}

// GET /api/van-stock/:empId?date: that day per unit, opening (what was left
// from earlier days), in, out and closing. The shape of GET /api/stock/movements.
async function book(user, empId, date) {
  const pool = await getPool();
  if (user.kind === 'employee' && user.id !== empId) throw notFound('Van not found');
  await assertOwned(pool, 'employee', empId, user.company_id, 'employee');
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, empId)
    .input('d', sql.Date, date).query(`
      SELECT m.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit,
             COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box,
             SUM(CASE WHEN m.movement_date < @d THEN m.qty ELSE 0 END) AS opening,
             SUM(CASE WHEN m.movement_date = @d AND m.qty > 0 THEN m.qty ELSE 0 END) AS qty_in,
             -SUM(CASE WHEN m.movement_date = @d AND m.qty < 0 THEN m.qty ELSE 0 END) AS qty_out,
             SUM(CASE WHEN m.movement_date <= @d THEN m.qty ELSE 0 END) AS closing
      FROM order_book.van_stock_movements m
      JOIN dbo.product_subitems ps ON ps.sub_item_id = m.sub_item_id JOIN dbo.products p ON p.product_id = ps.product_id
      WHERE m.company_id = @cid AND m.employee_id = @emp
      GROUP BY m.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit, ps.quantity_per_box, p.quantity_per_box
      HAVING SUM(CASE WHEN m.movement_date <= @d THEN m.qty ELSE 0 END) <> 0
          OR SUM(CASE WHEN m.movement_date = @d THEN ABS(m.qty) ELSE 0 END) <> 0
      ORDER BY p.product_name`);
  return {
    from: date, to: date,
    units: r.recordset.map(u => ({
      ...u, opening: Number(u.opening), qty_in: Number(u.qty_in), qty_out: Number(u.qty_out), closing: Number(u.closing),
    })),
  };
}

module.exports = { sell, putBack, reverse, adjust, list, book };
