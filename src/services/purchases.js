// Bills from suppliers (migration 024; FEATURE_PLAN.md Phase 5; Billing
// Software's vendor_bills.js and vendorBillMath.computeTotals).
// - Lines are priced by the same money engine as sales (src/lib/money.js):
//   boxes + loose pieces at a rate per box, a % discount, exclusive GST.
// - Free (scheme) pieces come into stock but cost nothing, so they lower the
//   unit cost. GST is a cost only when it can't be claimed back (itc_eligible).
// - An edit or delete reverses the bill's stock first; refused once goods of
//   its batches were sold (correct the stock with an adjustment then).
const { sql, getPool, withTransaction } = require('../db');
const { notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { priceOrder, toRupees, toPaise } = require('../lib/money');
const { isInterState, splitTax, stateOfGstin } = require('../lib/gst');
const stock = require('./stock');

const isDuplicate = err => err.number === 2627 || err.number === 2601;
const iso = d => (d instanceof Date ? d.toISOString().slice(0, 10) : d ? String(d).slice(0, 10) : null);

// The company's units for the lines (validates ownership; names and box sizes).
async function unitsFor(tx, companyId, lines) {
  const out = [];
  for (const l of lines) {
    const r = await tx.request().input('sid', sql.Int, l.sub_item_id).input('cid', sql.NVarChar(30), companyId).query(`
      SELECT ps.sub_item_id, p.product_id, p.product_name, ps.measuring_unit, ps.available_unit, p.hsn_code,
             COALESCE(ps.quantity_per_box, p.quantity_per_box) AS qpb
      FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
      WHERE ps.sub_item_id = @sid AND p.company_id = @cid`);
    if (!r.recordset[0]) throw notFound(`Product unit ${l.sub_item_id} not found`);
    out.push(r.recordset[0]);
  }
  return out;
}

// Prices a bill: { lines (priced, paise), split, subtotal, discount, taxable, round_off, total }.
function priceBill(b, cats, companyState) {
  const lines = b.lines.map((l, i) => ({
    price: l.rate, quantity: l.quantity, loose_qty: cats[i].qpb ? l.loose_qty : 0, qty_per_box: cats[i].qpb,
    discount_pct: l.discount_pct, tax_rate: l.tax_rate,
  }));
  const priced = priceOrder(lines, { gst: true, discount_amount: b.discount_amount });
  const supplierState = b.supplier_gstin ? stateOfGstin(b.supplier_gstin) : null;
  const split = splitTax(priced.lines.map((p, i) => ({ tax_rate: lines[i].tax_rate, tax: p.tax })),
    isInterState(companyState, supplierState));
  const ro = toPaise(b.round_off || 0);
  return { priced, split, supplierState, ro, total: priced.total + ro };
}

/**
 * Create (purchaseId null) or replace a bill. b: { supplier_name,
 * supplier_gstin?, bill_no, bill_date, discount_amount?, round_off?,
 * itc_eligible, payment_status, amount_paid, notes?, lines: [{ sub_item_id,
 * quantity, loose_qty, free_qty, rate, discount_pct, tax_rate, hsn_code?,
 * batch_no?, mfg_date?, expiry_date? }] }. Returns the purchase id.
 */
async function save(user, b, purchaseId = null) {
  let id;
  try {
    id = await withTransaction(async tx => {
      const co = (await tx.request().input('cid', sql.NVarChar(30), user.company_id)
        .query('SELECT state_code FROM order_book.company WHERE company_id = @cid')).recordset[0];
      const cats = await unitsFor(tx, user.company_id, b.lines);
      const bill = priceBill(b, cats, co.state_code);
      const head = tx.request()
        .input('cid', sql.NVarChar(30), user.company_id).input('supplier', sql.NVarChar(100), b.supplier_name)
        .input('gstin', sql.NVarChar(15), b.supplier_gstin ?? null).input('state', sql.Char(2), bill.supplierState)
        .input('no', sql.NVarChar(30), b.bill_no).input('date', sql.Date, b.bill_date)
        .input('subtotal', sql.Decimal(12, 2), toRupees(bill.priced.subtotal))
        .input('disc', sql.Decimal(12, 2), toRupees(bill.priced.discount))
        .input('taxable', sql.Decimal(12, 2), toRupees(bill.priced.taxable))
        .input('cgst', sql.Decimal(12, 2), toRupees(bill.split.cgst)).input('sgst', sql.Decimal(12, 2), toRupees(bill.split.sgst))
        .input('igst', sql.Decimal(12, 2), toRupees(bill.split.igst))
        .input('ro', sql.Decimal(6, 2), toRupees(bill.ro)).input('total', sql.Decimal(12, 2), toRupees(bill.total))
        .input('itc', sql.Bit, b.itc_eligible).input('pay', sql.NVarChar(10), b.payment_status)
        .input('paid', sql.Decimal(12, 2), b.amount_paid).input('notes', sql.NVarChar(500), b.notes ?? null)
        .input('kind', sql.NVarChar(10), user.kind).input('by', sql.Int, user.id).input('id', sql.Int, purchaseId);

      let pid = purchaseId;
      if (purchaseId) {
        const cur = await tx.request().input('id', sql.Int, purchaseId).input('cid', sql.NVarChar(30), user.company_id)
          .query(`SELECT purchase_id FROM order_book.purchase_bills WITH (UPDLOCK)
                  WHERE purchase_id = @id AND company_id = @cid AND deleted_at IS NULL`);
        if (!cur.recordset[0]) throw notFound('Purchase not found');
        await stock.assertUnsold(tx, purchaseId);
        await stock.reverse(tx, user, 'purchase', purchaseId);
        await stock.retireBatches(tx, purchaseId);
        await tx.request().input('id', sql.Int, purchaseId)
          .query('DELETE FROM order_book.purchase_bill_items WHERE purchase_id = @id');
        await head.query(`UPDATE order_book.purchase_bills SET supplier_name = @supplier, supplier_gstin = @gstin,
            supplier_state = @state, bill_no = @no, bill_date = @date, subtotal = @subtotal, discount_amount = @disc,
            taxable_amount = @taxable, cgst = @cgst, sgst = @sgst, igst = @igst, round_off = @ro, total = @total,
            itc_eligible = @itc, payment_status = @pay, amount_paid = @paid, notes = @notes, updated_at = SYSUTCDATETIME()
          WHERE purchase_id = @id`);
      } else {
        pid = (await head.query(`INSERT INTO order_book.purchase_bills (company_id, supplier_name, supplier_gstin,
            supplier_state, bill_no, bill_date, subtotal, discount_amount, taxable_amount, cgst, sgst, igst, round_off,
            total, itc_eligible, payment_status, amount_paid, notes, created_by_kind, created_by_id)
          OUTPUT inserted.purchase_id
          VALUES (@cid, @supplier, @gstin, @state, @no, @date, @subtotal, @disc, @taxable, @cgst, @sgst, @igst, @ro,
            @total, @itc, @pay, @paid, @notes, @kind, @by)`)).recordset[0].purchase_id;
      }

      const received = [];
      for (const [i, l] of b.lines.entries()) {
        const p = bill.priced.lines[i];
        const cat = cats[i];
        const loose = cat.qpb ? l.loose_qty : 0;
        const r = await tx.request().input('pid', sql.Int, pid).input('prod', sql.Int, cat.product_id)
          .input('sid', sql.Int, cat.sub_item_id)
          .input('name', sql.NVarChar(100), `${cat.product_name}${cat.available_unit != null ? ` ${Number(cat.available_unit)} ${cat.measuring_unit || ''}`.trimEnd() : ''}`)
          .input('qty', sql.Int, l.quantity).input('loose', sql.Int, loose).input('qpb', sql.Int, cat.qpb)
          .input('free', sql.Int, l.free_qty).input('rate', sql.Decimal(10, 2), l.rate)
          .input('dpct', sql.Decimal(5, 2), l.discount_pct).input('tax_rate', sql.Decimal(5, 2), l.tax_rate)
          .input('hsn', sql.NVarChar(8), l.hsn_code ?? cat.hsn_code ?? null)
          .input('taxable', sql.Decimal(12, 2), toRupees(p.taxable)).input('tax', sql.Decimal(12, 2), toRupees(p.tax))
          .input('total', sql.Decimal(12, 2), toRupees(p.total))
          .input('batch', sql.NVarChar(30), l.batch_no ?? null).input('mfg', sql.Date, l.mfg_date ?? null)
          .input('exp', sql.Date, l.expiry_date ?? null)
          .query(`INSERT INTO order_book.purchase_bill_items (purchase_id, product_id, sub_item_id, product_name, quantity,
                    loose_qty, qty_per_box, free_qty, rate, discount_pct, tax_rate, hsn_code, taxable_amount, tax_amount,
                    total_price, batch_no, mfg_date, expiry_date)
                  OUTPUT inserted.purchase_item_id
                  VALUES (@pid, @prod, @sid, @name, @qty, @loose, @qpb, @free, @rate, @dpct, @tax_rate, @hsn, @taxable,
                    @tax, @total, @batch, @mfg, @exp)`);
        received.push({
          purchase_item_id: r.recordset[0].purchase_item_id, sub_item_id: cat.sub_item_id,
          pieces: stock.units(l.quantity, loose, cat.qpb) + l.free_qty,
          cost: p.taxable + (b.itc_eligible ? 0 : p.tax),
          batch_no: l.batch_no, mfg_date: l.mfg_date, expiry_date: l.expiry_date,
        });
      }
      await stock.receive(tx, user, pid, b.bill_date, received);
      return pid;
    });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    throw conflict(`Bill ${b.bill_no} of ${b.supplier_name} is already entered.`, 'PURCHASE_DUPLICATE');
  }
  await audit(user, purchaseId ? 'purchase.update' : 'purchase.create', {
    entityId: id, label: b.bill_no, newValues: { supplier: b.supplier_name, lines: b.lines.length },
  });
  return id;
}

async function remove(user, purchaseId) {
  await withTransaction(async tx => {
    const r = await tx.request().input('id', sql.Int, purchaseId).input('cid', sql.NVarChar(30), user.company_id)
      .query(`SELECT purchase_id FROM order_book.purchase_bills WITH (UPDLOCK)
              WHERE purchase_id = @id AND company_id = @cid AND deleted_at IS NULL`);
    if (!r.recordset[0]) throw notFound('Purchase not found');
    await stock.assertUnsold(tx, purchaseId);
    await stock.reverse(tx, user, 'purchase', purchaseId);
    await stock.retireBatches(tx, purchaseId);
    await tx.request().input('id', sql.Int, purchaseId)
      .query('UPDATE order_book.purchase_bills SET deleted_at = SYSUTCDATETIME() WHERE purchase_id = @id');
  });
  await audit(user, 'purchase.delete', { entityId: purchaseId });
}

const shapeBill = b => ({ ...b, bill_date: iso(b.bill_date) });

// q: { from, to, supplier }. ponytail: newest 1000.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .input('supplier', sql.NVarChar(100), q.supplier ?? null)
    .query(`SELECT TOP 1000 purchase_id, supplier_name, supplier_gstin, bill_no, bill_date, taxable_amount, cgst, sgst,
              igst, total, itc_eligible, payment_status, amount_paid, created_at
            FROM order_book.purchase_bills
            WHERE company_id = @cid AND deleted_at IS NULL AND (@from IS NULL OR bill_date >= @from)
              AND (@to IS NULL OR bill_date <= @to) AND (@supplier IS NULL OR supplier_name = @supplier)
            ORDER BY bill_date DESC, purchase_id DESC`);
  return r.recordset.map(shapeBill);
}

async function get(user, purchaseId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, purchaseId).input('cid', sql.NVarChar(30), user.company_id)
    .query('SELECT * FROM order_book.purchase_bills WHERE purchase_id = @id AND company_id = @cid AND deleted_at IS NULL');
  if (!r.recordset[0]) throw notFound('Purchase not found');
  const items = await pool.request().input('id', sql.Int, purchaseId)
    .query('SELECT * FROM order_book.purchase_bill_items WHERE purchase_id = @id ORDER BY purchase_item_id');
  return {
    ...shapeBill(r.recordset[0]),
    items: items.recordset.map(i => ({ ...i, mfg_date: iso(i.mfg_date), expiry_date: iso(i.expiry_date) })),
  };
}

// Suppliers: the distinct names on the bills (as Billing's GET /vendors).
async function suppliers(user) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT supplier_name, MAX(supplier_gstin) AS supplier_gstin, COUNT(*) AS bills, SUM(total) AS total,
           SUM(total - amount_paid) AS unpaid, MAX(bill_date) AS last_bill
    FROM order_book.purchase_bills WHERE company_id = @cid AND deleted_at IS NULL
    GROUP BY supplier_name ORDER BY supplier_name`);
  return r.recordset.map(s => ({ ...s, last_bill: iso(s.last_bill) }));
}

module.exports = { save, remove, list, get, suppliers, priceBill };
