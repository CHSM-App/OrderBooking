// Stock (migrations 023-025; FEATURE_PLAN.md Phase 5), in pieces.
// - product_subitems.stock_qty is the live figure; NULL = not tracked (a unit
//   is tracked from its opening stock or its first purchase).
// - Every change writes a signed stock_movements row naming its document
//   line; reversals read those rows back (no allocation table).
// - With batch tracking on, purchases open batches and sales take unbatched
//   (opening) stock first, then batches first-expiry-first-out (FEFO).
// - Nothing moves while inventory is off; reversals still follow the rows.
// Functions taking `tx` run inside the document's own transaction.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');

const todayIst = () => nowIst().toISOString().slice(0, 10);
const units = (quantity, loose, qpb) => (qpb ? quantity * qpb + (loose || 0) : quantity);
const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d ? String(d).slice(0, 10) : null);

async function switchesOf(requester, companyId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId)
    .query('SELECT inventory_enabled, batch_tracking_enabled, van_sales_enabled FROM order_book.company WHERE company_id = @cid');
  return r.recordset[0] || {};
}

// Which stock [qty] pieces come from: [unbatched] pieces first, then the
// batches in the order given (FEFO), never more than a batch holds. Pure.
// Returns { unbatched, takes: [{ batch_id, take }], short } (short: pieces
// there was no stock for; they go negative on the unbatched stock).
function fefoPlan(qty, unbatched, batches) {
  let left = qty;
  const fromUnbatched = Math.min(left, Math.max(unbatched, 0));
  left -= fromUnbatched;
  const takes = [];
  for (const b of batches) {
    if (left <= 0) break;
    const take = Math.min(left, Number(b.qty_remaining));
    if (take > 0) {
      takes.push({ batch_id: b.batch_id, take });
      left -= take;
    }
  }
  return { unbatched: fromUnbatched, takes, short: left };
}

// FEFO order: the soonest expiry first (no expiry last), then the oldest.
const FEFO = 'ORDER BY CASE WHEN expiry_date IS NULL THEN 1 ELSE 0 END, expiry_date, created_at, batch_id';

async function move(tx, user, m) {
  await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('sid', sql.Int, m.sub_item_id)
    .input('batch', sql.Int, m.batch_id ?? null).input('qty', sql.Decimal(12, 3), m.qty)
    .input('type', sql.NVarChar(10), m.type).input('rt', sql.NVarChar(15), m.ref_type ?? null)
    .input('rid', sql.Int, m.ref_id ?? null).input('rl', sql.Int, m.ref_line_id ?? null)
    .input('date', sql.Date, m.date ?? todayIst()).input('kind', sql.NVarChar(10), user.kind ?? null)
    .input('by', sql.Int, user.id ?? null).input('note', sql.NVarChar(200), m.note ?? null)
    .query(`INSERT INTO order_book.stock_movements (company_id, sub_item_id, batch_id, qty, type, ref_type, ref_id,
              ref_line_id, movement_date, created_by_kind, created_by_id, note)
            VALUES (@cid, @sid, @batch, @qty, @type, @rt, @rid, @rl, @date, @kind, @by, @note);
            UPDATE dbo.product_subitems SET stock_qty = ISNULL(stock_qty, 0) + @qty WHERE sub_item_id = @sid;
            IF @batch IS NOT NULL UPDATE order_book.stock_batches SET qty_remaining = qty_remaining + @qty WHERE batch_id = @batch;`);
}

// Sale movements in one statement per 400 (was three per movement).
// base: { type, ref_type, ref_id, date }; moves: [{ sub_item_id, batch_id, qty, ref_line_id }].
async function moveMany(tx, user, base, moves) {
  for (let at = 0; at < moves.length; at += 400) {
    const req = tx.request().input('cid', sql.NVarChar(30), user.company_id)
      .input('type', sql.NVarChar(10), base.type).input('rt', sql.NVarChar(15), base.ref_type ?? null)
      .input('rid', sql.Int, base.ref_id ?? null).input('date', sql.Date, base.date ?? todayIst())
      .input('kind', sql.NVarChar(10), user.kind ?? null).input('by', sql.Int, user.id ?? null);
    const values = moves.slice(at, at + 400).map((m, k) => {
      req.input(`s${k}`, sql.Int, m.sub_item_id).input(`b${k}`, sql.Int, m.batch_id ?? null)
        .input(`q${k}`, sql.Decimal(12, 3), m.qty).input(`l${k}`, sql.Int, m.ref_line_id ?? null);
      return `(${k}, @s${k}, @b${k}, @q${k}, @l${k})`;
    });
    await req.query(`
      DECLARE @m TABLE (n INT, sid INT, batch INT, qty DECIMAL(12, 3), rl INT);
      INSERT INTO @m VALUES ${values.join(', ')};
      INSERT INTO order_book.stock_movements (company_id, sub_item_id, batch_id, qty, type, ref_type, ref_id,
        ref_line_id, movement_date, created_by_kind, created_by_id, note)
        SELECT @cid, sid, batch, qty, @type, @rt, @rid, rl, @date, @kind, @by, NULL FROM @m ORDER BY n;
      UPDATE ps SET stock_qty = ISNULL(ps.stock_qty, 0) + m.qty
        FROM dbo.product_subitems ps JOIN (SELECT sid, SUM(qty) AS qty FROM @m GROUP BY sid) m ON m.sid = ps.sub_item_id;
      UPDATE b SET qty_remaining = b.qty_remaining + m.qty
        FROM order_book.stock_batches b
        JOIN (SELECT batch, SUM(qty) AS qty FROM @m WHERE batch IS NOT NULL GROUP BY batch) m ON m.batch = b.batch_id;`);
  }
}

// The weighted-average purchase cost of each unit, per piece: free goods
// lower it; GST counts only when it can't be claimed back. Map sub_item_id ->
// cost; a unit never bought is missing.
async function averageCosts(tx, companyId, subItemIds) {
  const req = tx.request().input('cid', sql.NVarChar(30), companyId);
  subItemIds.forEach((id, i) => req.input(`s${i}`, sql.Int, id));
  const r = await req.query(`
    SELECT pi.sub_item_id,
           SUM(pi.taxable_amount + CASE WHEN pb.itc_eligible = 1 THEN 0 ELSE pi.tax_amount END)
           / NULLIF(SUM(CASE WHEN pi.qty_per_box > 0 THEN pi.quantity * pi.qty_per_box + pi.loose_qty ELSE pi.quantity END
                        + pi.free_qty), 0) AS cost
    FROM order_book.purchase_bill_items pi JOIN order_book.purchase_bills pb ON pb.purchase_id = pi.purchase_id
    WHERE pb.company_id = @cid AND pb.deleted_at IS NULL
      AND pi.sub_item_id IN (${subItemIds.map((_, i) => `@s${i}`).join(', ')})
    GROUP BY pi.sub_item_id`);
  return new Map(r.recordset.filter(x => x.cost != null).map(x => [x.sub_item_id, Number(x.cost)]));
}

// Open batches of each unit, locked, FEFO: Map sub_item_id -> [batch].
async function openBatches(tx, subItemIds) {
  const req = tx.request();
  subItemIds.forEach((id, i) => req.input(`s${i}`, sql.Int, id));
  const r = await req.query(`
    SELECT sub_item_id, batch_id, batch_no, expiry_date, unit_cost, qty_remaining FROM order_book.stock_batches WITH (UPDLOCK)
    WHERE sub_item_id IN (${subItemIds.map((_, i) => `@s${i}`).join(', ')}) AND qty_remaining > 0 ${FEFO}`);
  const of = new Map();
  for (const b of r.recordset) {
    if (!of.has(b.sub_item_id)) of.set(b.sub_item_id, []);
    of.get(b.sub_item_id).push({ ...b, qty_remaining: Number(b.qty_remaining) });
  }
  return of;
}

// The tracked units among [ids], locked for this transaction.
async function lockUnits(tx, companyId, ids) {
  if (!ids.length) return new Map();
  const req = tx.request().input('cid', sql.NVarChar(30), companyId);
  ids.forEach((id, i) => req.input(`s${i}`, sql.Int, id));
  const r = await req.query(`
    SELECT ps.sub_item_id, ps.stock_qty FROM dbo.product_subitems ps WITH (UPDLOCK)
    JOIN dbo.products p ON p.product_id = ps.product_id
    WHERE p.company_id = @cid AND ps.sub_item_id IN (${ids.map((_, i) => `@s${i}`).join(', ')})`);
  return new Map(r.recordset.map(u => [u.sub_item_id, u.stock_qty == null ? null : Number(u.stock_qty)]));
}

// What the vans hold of each unit (migration 039): Map sub_item_id -> pieces.
// Only positive balances: a van sold below zero offline holds nothing.
// The godown has the unit's stock_qty less this.
const VAN_HELD_SQL = `SELECT sub_item_id, SUM(qty) AS qty FROM order_book.van_stock_movements
  WHERE company_id = @cid GROUP BY employee_id, sub_item_id HAVING SUM(qty) > 0`;
async function vanHeld(tx, companyId, ids) {
  if (!ids.length) return new Map();
  const req = tx.request().input('cid', sql.NVarChar(30), companyId);
  ids.forEach((id, i) => req.input(`s${i}`, sql.Int, id));
  const r = await req.query(`SELECT sub_item_id, SUM(qty) AS qty FROM (${VAN_HELD_SQL}) v
    WHERE sub_item_id IN (${ids.map((_, i) => `@s${i}`).join(', ')}) GROUP BY sub_item_id`);
  return new Map(r.recordset.map(v => [v.sub_item_id, Number(v.qty)]));
}

/**
 * Stock out for a sale. lines: [{ sub_item_id, units, ref_line_id, name }].
 * Without allowNegative, a line short of stock throws 409 STOCK_SHORT with
 * details [{ sub_item_id, name, available, needed }]. An offline van sale
 * passes allowNegative: it is accepted and the stock goes negative.
 * Returns Map ref_line_id -> { unit_cost, batch_label } for tracked lines.
 */
async function out(tx, user, refType, refId, lines, { allowNegative = false, date } = {}) {
  const sw = await switchesOf(tx, user.company_id);
  const result = new Map();
  if (!sw.inventory_enabled) return result;
  const stock = await lockUnits(tx, user.company_id, [...new Set(lines.filter(l => l.sub_item_id).map(l => l.sub_item_id))]);
  const tracked = lines.filter(l => l.sub_item_id && stock.get(l.sub_item_id) != null && l.units > 0);

  if (!allowNegative) {
    // The office sells from the godown: what the vans hold is not available.
    const need = new Map();
    for (const l of tracked) need.set(l.sub_item_id, (need.get(l.sub_item_id) || 0) + l.units);
    const onVans = await vanHeld(tx, user.company_id, [...need.keys()]);
    const godown = sid => stock.get(sid) - (onVans.get(sid) ?? 0);
    const shorts = [...need].filter(([sid, n]) => godown(sid) < n).map(([sid, n]) => ({
      sub_item_id: sid, name: tracked.find(l => l.sub_item_id === sid).name, available: godown(sid), needed: n,
    }));
    if (shorts.length) {
      throw conflict(`Not enough stock: ${shorts.map(s => `${s.name} (${s.available} of ${s.needed})`).join(', ')}`,
        'STOCK_SHORT', shorts);
    }
  }

  if (!tracked.length) return result;

  // Batches and average costs read once for every line (were two queries a
  // line); a unit on two lines: the second takes what the first left.
  const sids = [...new Set(tracked.map(l => l.sub_item_id))];
  const batchesOf = sw.batch_tracking_enabled ? await openBatches(tx, sids) : new Map();
  const avgOf = await averageCosts(tx, user.company_id, sids);
  const moves = [];
  for (const l of tracked) {
    const batches = (batchesOf.get(l.sub_item_id) ?? []).filter(b => b.qty_remaining > 0);
    const unbatched = stock.get(l.sub_item_id) - batches.reduce((s, b) => s + b.qty_remaining, 0);
    const plan = fefoPlan(l.units, unbatched, batches);
    const base = { sub_item_id: l.sub_item_id, ref_line_id: l.ref_line_id };
    if (plan.unbatched + plan.short > 0) moves.push({ ...base, qty: -(plan.unbatched + plan.short) });
    for (const t of plan.takes) moves.push({ ...base, batch_id: t.batch_id, qty: -t.take });
    stock.set(l.sub_item_id, stock.get(l.sub_item_id) - l.units);

    // What it cost: the batches' own cost, the rest at the purchase average.
    const byId = new Map(batches.map(b => [b.batch_id, b]));
    for (const t of plan.takes) byId.get(t.batch_id).qty_remaining -= t.take;
    const avg = avgOf.get(l.sub_item_id) ?? null;
    let cost = 0;
    let known = true;
    for (const t of plan.takes) {
      const c = byId.get(t.batch_id).unit_cost ?? avg;
      if (c == null) known = false; else cost += t.take * Number(c);
    }
    if (plan.unbatched + plan.short > 0) {
      if (avg == null) known = false; else cost += (plan.unbatched + plan.short) * avg;
    }
    const label = plan.takes.map(t => {
      const b = byId.get(t.batch_id);
      const exp = iso(b.expiry_date);
      return `${b.batch_no}${exp ? ` exp ${exp.slice(5, 7)}/${exp.slice(2, 4)}` : ''}`;
    }).join(', ').slice(0, 100);
    result.set(l.ref_line_id, { unit_cost: known ? Math.round((cost / l.units) * 10000) / 10000 : null, batch_label: label || null });
  }
  await moveMany(tx, user, { type: 'sale', ref_type: refType, ref_id: refId, date }, moves);
  return result;
}

const hasMoved = async (tx, refType, refId) => (await tx.request().input('rt', sql.NVarChar(15), refType)
  .input('rid', sql.Int, refId)
  .query('SELECT TOP 1 1 AS x FROM order_book.stock_movements WHERE ref_type = @rt AND ref_id = @rid')).recordset.length > 0;

// Delivered with invoicing off: the order's lines leave stock (never refused:
// the goods already went). Once per order.
async function outForOrder(tx, user, orderId) {
  if (await hasMoved(tx, 'order', orderId)) return;
  const lines = (await tx.request().input('id', sql.Int, orderId).query(`
    SELECT order_item_id, sub_item_id, quantity, loose_qty, qty_per_box, product_name
    FROM order_book.order_items WHERE order_id = @id`)).recordset;
  await out(tx, user, 'order', orderId, lines.map(l => ({
    sub_item_id: l.sub_item_id, units: units(l.quantity, l.loose_qty, l.qty_per_box), ref_line_id: l.order_item_id,
    name: l.product_name,
  })), { allowNegative: true });
}

// What a sale line still holds out, per batch (null = unbatched): taken by
// the sale minus what returns and earlier put-backs brought in. saleLine:
// { ref_type, ref_line_id } of the sale rows; returnLine: the ref_line_id
// credit-note rows use (the invoice_item_id).
async function heldOut(tx, saleRefType, saleRefId, saleLineId, returnLineId) {
  const r = await tx.request().input('rt', sql.NVarChar(15), saleRefType).input('rid', sql.Int, saleRefId)
    .input('sl', sql.Int, saleLineId ?? null).input('rl', sql.Int, returnLineId ?? null).query(`
      SELECT m.sub_item_id, m.batch_id, -SUM(m.qty) AS held, MAX(b.expiry_date) AS expiry_date
      FROM order_book.stock_movements m LEFT JOIN order_book.stock_batches b ON b.batch_id = m.batch_id
      WHERE (m.ref_type = @rt AND m.ref_id = @rid AND (@sl IS NULL OR m.ref_line_id = @sl))
         OR (@rl IS NOT NULL AND m.ref_type = 'credit_note' AND m.ref_line_id = @rl)
      GROUP BY m.sub_item_id, m.batch_id
      HAVING -SUM(m.qty) > 0
      -- Last taken first: batches latest expiry first, unbatched stock last.
      ORDER BY CASE WHEN m.batch_id IS NULL THEN 1 ELSE 0 END, MAX(b.expiry_date) DESC`);
  return r.recordset.map(x => ({ ...x, held: Number(x.held) }));
}

// Invoice (or delivered order) cancelled: everything it still holds out comes back.
async function putBackAll(tx, user, refType, refId) {
  const held = await heldOut(tx, refType, refId, null, null);
  for (const h of held) {
    await move(tx, user, { sub_item_id: h.sub_item_id, batch_id: h.batch_id, qty: h.held, type: 'cancel', ref_type: refType, ref_id: refId });
  }
}

/**
 * Goods back on the shelf from a credit note line. line: { invoice_id,
 * invoice_item_id, order_id, order_item_id, sub_item_id, units }. They go back
 * into the batches the sale took them from (last taken first); anything more
 * (a sale from before stock was on) goes to unbatched stock.
 */
async function returnToStock(tx, user, cnId, line) {
  const sw = await switchesOf(tx, user.company_id);
  const stock = await lockUnits(tx, user.company_id, line.sub_item_id ? [line.sub_item_id] : []);
  if (!line.sub_item_id || stock.get(line.sub_item_id) == null) return; // not tracked
  let held = await heldOut(tx, 'invoice', line.invoice_id, line.invoice_item_id, line.invoice_item_id);
  if (!held.length && line.order_id) {
    // Delivered (and stocked out) before it was invoiced.
    held = await heldOut(tx, 'order', line.order_id, line.order_item_id, line.invoice_item_id);
  }
  let left = line.units;
  const base = { sub_item_id: line.sub_item_id, type: 'return', ref_type: 'credit_note', ref_id: cnId, ref_line_id: line.invoice_item_id };
  for (const h of held) {
    if (left <= 0) break;
    const back = Math.min(left, h.held);
    await move(tx, user, { ...base, batch_id: h.batch_id, qty: back });
    left -= back;
  }
  if (left > 0 && (sw.inventory_enabled || held.length)) await move(tx, user, { ...base, qty: left });
}

// Undo every movement of a document (a cancelled credit note, an edited or
// deleted purchase): one opposite row each.
async function reverse(tx, user, refType, refId, type = 'cancel') {
  const rows = (await tx.request().input('rt', sql.NVarChar(15), refType).input('rid', sql.Int, refId).query(`
    SELECT sub_item_id, batch_id, ref_line_id, SUM(qty) AS qty FROM order_book.stock_movements
    WHERE ref_type = @rt AND ref_id = @rid GROUP BY sub_item_id, batch_id, ref_line_id HAVING SUM(qty) <> 0`)).recordset;
  for (const r of rows) {
    await move(tx, user, { sub_item_id: r.sub_item_id, batch_id: r.batch_id, qty: -Number(r.qty), type, ref_type: refType, ref_id: refId, ref_line_id: r.ref_line_id });
  }
}

/**
 * A purchase's goods into stock. lines: purchase lines with purchase_item_id,
 * sub_item_id, pieces (paid + free), cost (paise of what the line cost),
 * batch_no, mfg_date, expiry_date. A first purchase starts tracking the unit.
 */
async function receive(tx, user, purchaseId, date, lines) {
  const sw = await switchesOf(tx, user.company_id);
  if (!sw.inventory_enabled) return;
  await lockUnits(tx, user.company_id, [...new Set(lines.filter(l => l.sub_item_id).map(l => l.sub_item_id))]);
  for (const l of lines) {
    if (!l.sub_item_id || l.pieces <= 0) continue;
    let batchId = null;
    if (sw.batch_tracking_enabled) {
      const b = await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('sid', sql.Int, l.sub_item_id)
        .input('no', sql.NVarChar(30), l.batch_no || `P${purchaseId}`).input('mfg', sql.Date, l.mfg_date ?? null)
        .input('exp', sql.Date, l.expiry_date ?? null).input('cost', sql.Decimal(12, 4), l.cost / 100 / l.pieces)
        .input('qty', sql.Decimal(12, 3), l.pieces).input('pid', sql.Int, purchaseId).query(`
          INSERT INTO order_book.stock_batches (company_id, sub_item_id, batch_no, mfg_date, expiry_date, unit_cost,
            qty_received, qty_remaining, purchase_id)
          OUTPUT inserted.batch_id VALUES (@cid, @sid, @no, @mfg, @exp, @cost, @qty, 0, @pid)`);
      batchId = b.recordset[0].batch_id;
      await tx.request().input('b', sql.Int, batchId).input('id', sql.Int, l.purchase_item_id)
        .query('UPDATE order_book.purchase_bill_items SET batch_id = @b WHERE purchase_item_id = @id');
    }
    await move(tx, user, {
      sub_item_id: l.sub_item_id, batch_id: batchId, qty: l.pieces, type: 'purchase',
      ref_type: 'purchase', ref_id: purchaseId, ref_line_id: l.purchase_item_id, date,
    });
  }
}

// A purchase may be edited or deleted only while none of its batches was sold from.
async function assertUnsold(tx, purchaseId) {
  const r = await tx.request().input('pid', sql.Int, purchaseId).query(`
    SELECT TOP 1 batch_no FROM order_book.stock_batches WITH (UPDLOCK)
    WHERE purchase_id = @pid AND qty_remaining < qty_received`);
  if (r.recordset[0]) {
    throw conflict(`Goods of batch ${r.recordset[0].batch_no} from this purchase were already sold. `
      + 'Correct the stock with an adjustment instead.', 'PURCHASE_SOLD');
  }
}

// A reversed purchase's batches are emptied (kept: movements point at them).
async function retireBatches(tx, purchaseId) {
  await tx.request().input('pid', sql.Int, purchaseId)
    .query('UPDATE order_book.stock_batches SET qty_received = 0 WHERE purchase_id = @pid');
}

// ── Admin: opening stock, counts and damage ─────────────────────────────────

/**
 * b: { sub_item_id, mode: 'opening' | 'count' | 'damage', qty (pieces),
 * batch_id?, note? }. opening starts tracking a unit; count sets the figure
 * (of a batch, or the whole unit); damage writes pieces off.
 */
async function adjust(user, b) {
  await withTransaction(async tx => {
    const sw = await switchesOf(tx, user.company_id);
    if (!sw.inventory_enabled) throw conflict('Stock is off for this company. Turn it on in Company settings.', 'INVENTORY_OFF');
    const stock = await lockUnits(tx, user.company_id, [b.sub_item_id]);
    if (!stock.has(b.sub_item_id)) throw notFound('Unit not found');
    const current = stock.get(b.sub_item_id);
    let batch = null;
    if (b.batch_id) {
      batch = (await tx.request().input('id', sql.Int, b.batch_id).input('sid', sql.Int, b.sub_item_id)
        .query('SELECT batch_id, qty_remaining FROM order_book.stock_batches WITH (UPDLOCK) WHERE batch_id = @id AND sub_item_id = @sid')).recordset[0];
      if (!batch) throw notFound('Batch not found');
    }
    const base = { sub_item_id: b.sub_item_id, batch_id: batch?.batch_id, ref_type: 'adjust', note: b.note };
    if (b.mode === 'opening') {
      if (current != null) throw badRequest('This unit already has stock. Use a count to correct it.', 'STOCK_TRACKED');
      await move(tx, user, { ...base, batch_id: null, qty: b.qty, type: 'opening' });
    } else if (b.mode === 'count') {
      // A unit count is of the godown shelf; what the vans hold stays in the total.
      const onVans = batch ? 0 : (await vanHeld(tx, user.company_id, [b.sub_item_id])).get(b.sub_item_id) ?? 0;
      const diff = b.qty - (batch ? Number(batch.qty_remaining) : (current ?? 0) - onVans);
      if (diff !== 0) await move(tx, user, { ...base, qty: diff, type: 'adjust' });
    } else {
      await move(tx, user, { ...base, qty: -b.qty, type: 'damage' });
    }
  });
  await audit(user, 'stock.adjust', { entityId: b.sub_item_id, newValues: { mode: b.mode, qty: b.qty, batch_id: b.batch_id ?? null, note: b.note ?? null } });
}

// ── Reports ──────────────────────────────────────────────────────────────────

const UNITS_SQL = `
  SELECT ps.sub_item_id, p.product_id, p.product_name, ps.measuring_unit, ps.available_unit,
         COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box, ps.stock_qty, ps.low_stock_threshold, ps.barcode,
         (SELECT SUM(pi.taxable_amount + CASE WHEN pb.itc_eligible = 1 THEN 0 ELSE pi.tax_amount END)
                 / NULLIF(SUM(CASE WHEN pi.qty_per_box > 0 THEN pi.quantity * pi.qty_per_box + pi.loose_qty ELSE pi.quantity END
                              + pi.free_qty), 0)
          FROM order_book.purchase_bill_items pi JOIN order_book.purchase_bills pb ON pb.purchase_id = pi.purchase_id
          WHERE pb.deleted_at IS NULL AND pi.sub_item_id = ps.sub_item_id) AS avg_cost,
         (SELECT MIN(expiry_date) FROM order_book.stock_batches b WHERE b.sub_item_id = ps.sub_item_id AND b.qty_remaining > 0) AS next_expiry,
         (SELECT SUM(v.qty) FROM (${VAN_HELD_SQL}) v WHERE v.sub_item_id = ps.sub_item_id) AS van_qty
  FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
  WHERE p.company_id = @cid AND ISNULL(p.is_active, 1) = 1`;

const shapeUnit = u => ({
  ...u,
  stock_qty: u.stock_qty == null ? null : Number(u.stock_qty),
  low_stock_threshold: u.low_stock_threshold == null ? null : Number(u.low_stock_threshold),
  avg_cost: u.avg_cost == null ? null : Math.round(Number(u.avg_cost) * 100) / 100,
  value: u.stock_qty == null || u.avg_cost == null ? null : Math.round(Math.max(Number(u.stock_qty), 0) * Number(u.avg_cost) * 100) / 100,
  next_expiry: iso(u.next_expiry),
  van_qty: u.van_qty == null ? 0 : Number(u.van_qty),
});

// GET /api/stock: every unit; tracked ones with their stock and value.
async function summary(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`${UNITS_SQL} ORDER BY p.product_name, ps.sub_item_id`);
  const rows = r.recordset.map(shapeUnit);
  return { units: rows, value: Math.round(rows.reduce((s, u) => s + (u.value ?? 0), 0) * 100) / 100 };
}

// GET /api/stock/low: tracked units at or under their threshold (out of
// stock counts; negative stock from an offline sale shows here first).
async function low(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .query(`SELECT * FROM (${UNITS_SQL}) u WHERE stock_qty IS NOT NULL AND stock_qty <= ISNULL(low_stock_threshold, 0)
            ORDER BY stock_qty, product_name`);
  return r.recordset.map(shapeUnit);
}

// GET /api/stock/movements: per unit, opening / in / out / closing between
// from and to; with sub_item_id, that unit's rows too.
async function movements(user, { from, to, sub_item_id }) {
  const pool = await getPool();
  const req = () => pool.request().input('cid', sql.NVarChar(30), user.company_id).input('from', sql.Date, from)
    .input('to', sql.Date, to).input('sid', sql.Int, sub_item_id ?? null);
  const book = (await req().query(`
    SELECT m.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit,
           COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box,
           SUM(CASE WHEN m.movement_date < @from THEN m.qty ELSE 0 END) AS opening,
           SUM(CASE WHEN m.movement_date BETWEEN @from AND @to AND m.qty > 0 THEN m.qty ELSE 0 END) AS qty_in,
           -SUM(CASE WHEN m.movement_date BETWEEN @from AND @to AND m.qty < 0 THEN m.qty ELSE 0 END) AS qty_out,
           SUM(CASE WHEN m.movement_date <= @to THEN m.qty ELSE 0 END) AS closing
    FROM order_book.stock_movements m
    JOIN dbo.product_subitems ps ON ps.sub_item_id = m.sub_item_id JOIN dbo.products p ON p.product_id = ps.product_id
    WHERE m.company_id = @cid AND (@sid IS NULL OR m.sub_item_id = @sid)
    GROUP BY m.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit, ps.quantity_per_box, p.quantity_per_box
    ORDER BY p.product_name`)).recordset.map(b => ({
    ...b, opening: Number(b.opening), qty_in: Number(b.qty_in), qty_out: Number(b.qty_out), closing: Number(b.closing),
  }));
  if (!sub_item_id) return { from, to, units: book };
  const rows = (await req().query(`
    SELECT m.movement_id, m.movement_date, m.type, m.qty, m.ref_type, m.ref_id, m.note, b.batch_no
    FROM order_book.stock_movements m LEFT JOIN order_book.stock_batches b ON b.batch_id = m.batch_id
    WHERE m.company_id = @cid AND m.sub_item_id = @sid AND m.movement_date BETWEEN @from AND @to
    ORDER BY m.movement_date, m.movement_id`)).recordset.map(m => ({ ...m, movement_date: iso(m.movement_date), qty: Number(m.qty) }));
  return { from, to, units: book, rows };
}

// GET /api/stock/batches: open batches (sub_item_id optional), FEFO order;
// with days, only those expiring within that many days (expired included).
async function batches(user, { sub_item_id, days }) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('sid', sql.Int, sub_item_id ?? null)
    .input('until', sql.Date, days == null ? null : new Date(Date.parse(`${todayIst()}T00:00:00Z`) + days * 864e5))
    .query(`SELECT b.batch_id, b.sub_item_id, p.product_name, ps.measuring_unit, ps.available_unit,
                   COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qty_per_box, b.batch_no, b.mfg_date, b.expiry_date,
                   b.unit_cost, b.qty_received, b.qty_remaining, b.purchase_id
            FROM order_book.stock_batches b
            JOIN dbo.product_subitems ps ON ps.sub_item_id = b.sub_item_id JOIN dbo.products p ON p.product_id = ps.product_id
            WHERE b.company_id = @cid AND b.qty_remaining > 0 AND (@sid IS NULL OR b.sub_item_id = @sid)
              AND (@until IS NULL OR b.expiry_date <= @until)
            ORDER BY CASE WHEN b.expiry_date IS NULL THEN 1 ELSE 0 END, b.expiry_date, b.created_at`);
  return r.recordset.map(b => ({
    ...b, mfg_date: iso(b.mfg_date), expiry_date: iso(b.expiry_date),
    qty_received: Number(b.qty_received), qty_remaining: Number(b.qty_remaining),
    unit_cost: b.unit_cost == null ? null : Number(b.unit_cost),
  }));
}

module.exports = {
  todayIst, switchesOf, move, vanHeld,
  units, fefoPlan, out, outForOrder, hasMoved, putBackAll, returnToStock, reverse, receive, assertUnsold, retireBatches,
  adjust, summary, low, movements, batches,
};
