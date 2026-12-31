// Invoices (migration 020; FEATURE_PLAN.md Phase 2).
// - Office: an admin invoices a booked order (quantities may be lowered or
//   lines dropped for short supply). The order is re-priced by the money
//   engine with its own discounts, so an unchanged order invoices to the cent.
// - Van sale: an SO invoices at the shop, offline included, numbering from
//   their own series on the device. The server keeps the number as sent
//   (after checking it), creates the order delivered on the spot, prices
//   everything itself and records the device's total when it differs.
// Numbers are serialized on the company row (as Billing's BILL_SEQ_SQL).
// An invoice is never edited; cancelling keeps its number.
const crypto = require('crypto');
const { sql, getPool, withTransaction, contains, insertRows } = require('../db');
const { badRequest, notFound, conflict, forbidden } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { nowIst } = require('../lib/dates');
const { priceOrder, toRupees, toPaise, roundOff } = require('../lib/money');
const { isInterState, splitTax } = require('../lib/gst');
const numbering = require('../lib/numbering');
const { assertShopFor, assertOwned } = require('./scope');
const orders = require('./orders');
const stock = require('./stock');
const vanStock = require('./vanStock');
const { notify } = require('../lib/notify');
const live = require('../lib/live');

const isDuplicate = err => err.number === 2627 || err.number === 2601;
const todayIst = () => nowIst().toISOString().slice(0, 10);

// 16 base62 characters (Billing's receiptToken.js): the public link's key.
const TOKEN_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
function receiptToken() {
  const bytes = crypto.randomBytes(16);
  let out = '';
  for (let i = 0; i < 16; i++) out += TOKEN_CHARS[bytes[i] % 62];
  return out;
}

// The company's invoicing settings. lock: holds the company row until the
// transaction ends, which serializes invoice numbers.
async function companyFor(requester, companyId, lock = false) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT gst_enabled, invoicing_enabled, van_sales_enabled, round_off_enabled, invoice_prefix, state_code
    FROM order_book.company ${lock ? 'WITH (UPDLOCK, ROWLOCK)' : ''} WHERE company_id = @cid`);
  return r.recordset[0];
}

async function shopFor(requester, companyId, shopId) {
  const r = await requester.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), companyId)
    .query('SELECT shop_id, shop_name, gstin, state_code, address FROM dbo.shop_details WHERE shop_id = @id AND company_id = @cid');
  if (!r.recordset[0]) throw notFound('Shop not found');
  return r.recordset[0];
}

// charges: [{ name, amount, tax_rate }] (rupees) -> paise, taxed like an
// exclusive line when GST is on and a rate is given.
function priceCharges(charges, gst) {
  return (charges || []).map(c => {
    const amount = toPaise(c.amount);
    const rate = gst && c.tax_rate != null ? Number(c.tax_rate) : null;
    return { name: c.name, amount, tax_rate: rate, tax: rate ? Math.round((amount * rate) / 100) : 0 };
  });
}

// Writes the invoice and its lines and links the order. inv: { co, shop,
// orderId, employeeId, series, fy, seq, invoiceNo, date, lines, priced,
// charges, supplyType, clientInvoiceId, deviceId, clientTotal }. lines carry
// the snapshot fields (product_name, measuring_unit, ...). Returns { invoiceId, total }.
async function insertInvoice(tx, user, inv) {
  const interstate = isInterState(inv.co.state_code, inv.shop.state_code);
  const split = splitTax([
    ...inv.priced.lines.map((p, i) => ({ tax_rate: inv.lines[i].tax_rate, tax: p.tax })),
    ...inv.charges.map(c => ({ tax_rate: c.tax_rate, tax: c.tax })),
  ], interstate);
  const chargesTotal = inv.charges.reduce((s, c) => s + c.amount + c.tax, 0);
  const chargesTaxable = inv.charges.reduce((s, c) => s + c.amount, 0);
  const beforeRound = inv.priced.total + chargesTotal;
  const ro = roundOff(beforeRound, inv.co.round_off_enabled);
  const total = beforeRound + ro;

  const r = await tx.request()
    .input('cid', sql.NVarChar(30), user.company_id).input('no', sql.NVarChar(16), inv.invoiceNo)
    .input('series', sql.NVarChar(10), inv.series).input('fy', sql.SmallInt, inv.fy).input('seq', sql.Int, inv.seq)
    .input('date', sql.Date, inv.date).input('shop', sql.Int, inv.shop.shop_id).input('order', sql.Int, inv.orderId)
    .input('emp', sql.Int, inv.employeeId).input('kind', sql.NVarChar(10), user.kind).input('by', sql.Int, user.id)
    .input('client', sql.NVarChar(64), inv.clientInvoiceId ?? null).input('device', sql.NVarChar(64), inv.deviceId ?? null)
    .input('supply', sql.NVarChar(3), inv.supplyType)
    .input('pos', sql.Char(2), inv.shop.state_code || inv.co.state_code || null)
    .input('inter', sql.Bit, interstate).input('gst', sql.Bit, inv.co.gst_enabled)
    .input('bname', sql.NVarChar(100), inv.shop.shop_name).input('bgstin', sql.NVarChar(15), inv.shop.gstin)
    .input('baddr', sql.NVarChar(250), inv.shop.address).input('bstate', sql.Char(2), inv.shop.state_code)
    .input('subtotal', sql.Decimal(12, 2), toRupees(inv.priced.subtotal))
    .input('disc', sql.Decimal(12, 2), toRupees(inv.priced.discount))
    .input('taxable', sql.Decimal(12, 2), toRupees(inv.priced.taxable + chargesTaxable))
    .input('cgst', sql.Decimal(12, 2), toRupees(split.cgst)).input('sgst', sql.Decimal(12, 2), toRupees(split.sgst))
    .input('igst', sql.Decimal(12, 2), toRupees(split.igst))
    .input('charges', sql.NVarChar(sql.MAX), inv.charges.length ? JSON.stringify(inv.charges.map(c => ({
      name: c.name, amount: toRupees(c.amount), tax_rate: c.tax_rate, tax: toRupees(c.tax) }))) : null)
    .input('chargesAmt', sql.Decimal(12, 2), toRupees(chargesTotal))
    .input('ro', sql.Decimal(6, 2), toRupees(ro)).input('total', sql.Decimal(12, 2), toRupees(total))
    .input('clientTotal', sql.Decimal(12, 2),
      inv.clientTotal != null && toPaise(inv.clientTotal) !== total ? inv.clientTotal : null)
    .input('token', sql.Char(16), receiptToken())
    .query(`INSERT INTO order_book.invoices (company_id, invoice_no, series, fy, seq, invoice_date, shop_id, order_id,
              employee_id, created_by_kind, created_by_id, client_invoice_id, device_id, supply_type, place_of_supply,
              is_interstate, gst_applied, buyer_name, buyer_gstin, buyer_address, buyer_state, subtotal, discount_amount,
              taxable_amount, cgst, sgst, igst, charges, charges_amount, round_off, total, client_total, receipt_token)
            OUTPUT inserted.invoice_id
            VALUES (@cid, @no, @series, @fy, @seq, @date, @shop, @order, @emp, @kind, @by, @client, @device, @supply, @pos,
              @inter, @gst, @bname, @bgstin, @baddr, @bstate, @subtotal, @disc, @taxable, @cgst, @sgst, @igst, @charges,
              @chargesAmt, @ro, @total, @clientTotal, @token)`);
  const invoiceId = r.recordset[0].invoice_id;

  // The lines in one insert (was one round trip each); their ids in line order.
  const itemIds = await insertRows(tx, 'order_book.invoice_items', INVOICE_ITEM_COLUMNS, inv.lines.map((l, i) => {
    const p = inv.priced.lines[i];
    return [invoiceId, l.order_item_id ?? null, l.product_id, l.sub_item_id ?? null, l.product_name, l.measuring_unit,
      l.available_unit, l.mrp ?? null, l.quantity, l.loose_qty || 0, l.qty_per_box, l.price, l.list_price ?? null,
      l.discount_pct || 0, toRupees(p.line_discount + p.order_discount), l.tax_rate, l.hsn_code ?? null,
      toRupees(p.taxable), toRupees(p.tax), toRupees(p.total), l.scheme_id ?? null];
  }), 'invoice_item_id');

  // Link the order; stock goes out with the invoice (Phase 5), unless the
  // order already took it out when it was delivered with invoicing off.
  const movedAtDelivery = (await tx.request().input('order', sql.Int, inv.orderId).input('inv', sql.Int, invoiceId)
    .query(`UPDATE order_book.orders SET invoice_id = @inv WHERE order_id = @order;
            SELECT TOP 1 1 AS x FROM order_book.stock_movements WHERE ref_type = 'order' AND ref_id = @order;`))
    .recordset.length > 0;
  if (!movedAtDelivery) {
    const costs = await stock.out(tx, user, 'invoice', invoiceId, inv.lines.map((l, i) => ({
      sub_item_id: l.sub_item_id, units: units(l.quantity, l.loose_qty || 0, l.qty_per_box), ref_line_id: itemIds[i],
      name: l.product_name,
    })), { allowNegative: !!inv.allowNegative, date: inv.date });
    if (costs.size) {
      // What each line cost, in one update (≤ 200 lines × 3 parameters).
      const req = tx.request();
      const values = [...costs].map(([itemId, c], k) => {
        req.input(`i${k}`, sql.Int, itemId).input(`c${k}`, sql.Decimal(12, 4), c.unit_cost)
          .input(`l${k}`, sql.NVarChar(100), c.batch_label);
        return `(@i${k}, @c${k}, @l${k})`;
      });
      await req.query(`UPDATE ii SET unit_cost = v.cost, batch_label = v.label
                       FROM order_book.invoice_items ii JOIN (VALUES ${values.join(', ')}) v (id, cost, label)
                         ON ii.invoice_item_id = v.id`);
    }
  }
  return { invoiceId, total };
}

const INVOICE_ITEM_COLUMNS = [
  ['invoice_id', sql.Int], ['order_item_id', sql.Int], ['product_id', sql.Int], ['sub_item_id', sql.Int],
  ['product_name', sql.NVarChar(100)], ['measuring_unit', sql.NVarChar(50)], ['available_unit', sql.Decimal(10, 2)],
  ['mrp', sql.Decimal(10, 2)], ['quantity', sql.Int], ['loose_qty', sql.Int], ['qty_per_box', sql.Int],
  ['price', sql.Decimal(10, 2)], ['list_price', sql.Decimal(10, 2)], ['discount_pct', sql.Decimal(5, 2)],
  ['discount_amount', sql.Decimal(12, 2)], ['tax_rate', sql.Decimal(5, 2)], ['hsn_code', sql.NVarChar(8)],
  ['taxable_amount', sql.Decimal(12, 2)], ['tax_amount', sql.Decimal(12, 2)], ['total_price', sql.Decimal(12, 2)],
  ['scheme_id', sql.Int],
];

const units = (quantity, loose, qpb) => (qpb ? quantity * qpb + loose : quantity);

// A booked order to invoice, locked, with its lines as the invoice takes
// them (booked prices and discounts) and priced. spec: the office's
// changes, see createFromOrder. Returns { o, shop, lines, priced }.
async function orderForInvoice(tx, user, co, orderId, spec = null) {
  const o = (await tx.request().input('id', sql.Int, orderId).input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT order_id, shop_id, employee_id, cancelled_at, invoice_id, order_discount_pct, order_discount_amount, approval_status
    FROM order_book.orders WITH (UPDLOCK, ROWLOCK) WHERE order_id = @id AND company_id = @cid`)).recordset[0];
  if (!o) throw notFound('Order not found');
  if (o.cancelled_at) throw conflict('This order is cancelled.', 'ORDER_CANCELLED');
  if (o.approval_status === 'pending') throw conflict('This order is waiting for approval.', 'APPROVAL_PENDING');
  if (o.invoice_id) throw conflict('This order already has an invoice.', 'ORDER_INVOICED');
  const shop = await shopFor(tx, user.company_id, o.shop_id);
  const items = (await tx.request().input('id', sql.Int, o.order_id).query(`
    SELECT oi.order_item_id, oi.product_id, oi.sub_item_id, oi.product_name, oi.measuring_unit, oi.available_unit,
           oi.quantity, oi.loose_qty, oi.qty_per_box, oi.price, oi.list_price, oi.discount_pct, oi.line_discount_amount,
           oi.tax_rate, oi.hsn_code, p.tax_rate AS cur_tax_rate, p.hsn_code AS cur_hsn, p.price_inclusive_tax, ps.mrp,
           oi.scheme_id
    FROM order_book.order_items oi
    LEFT JOIN dbo.products p ON p.product_id = oi.product_id
    LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = oi.sub_item_id
    WHERE oi.order_id = @id ORDER BY oi.order_item_id`)).recordset;

  const lines = [];
  for (const it of items) {
    const s = spec ? spec.get(it.order_item_id) : null;
    if (spec && !s) continue; // dropped (short supply)
    const quantity = s?.quantity ?? it.quantity;
    const loose = s?.loose_qty ?? it.loose_qty;
    if (loose && (!it.qty_per_box || loose >= it.qty_per_box)) {
      throw badRequest(`${it.product_name}: pieces must be fewer than a box`);
    }
    if (units(quantity, loose, it.qty_per_box) > units(it.quantity, it.loose_qty, it.qty_per_box)) {
      throw badRequest(`${it.product_name}: an invoice can't have more than was ordered`);
    }
    if (units(quantity, loose, it.qty_per_box) === 0) continue;
    lines.push({
      order_item_id: it.order_item_id, product_id: it.product_id, sub_item_id: it.sub_item_id,
      product_name: it.product_name, measuring_unit: it.measuring_unit, available_unit: it.available_unit, mrp: it.mrp,
      quantity, loose_qty: loose, qty_per_box: it.qty_per_box,
      price: s?.price ?? it.price, list_price: it.list_price,
      discount_pct: it.discount_pct, discount_amount: it.line_discount_amount, scheme_id: it.scheme_id,
      // The order's rate; an order taken while GST was off takes today's catalogue rate.
      tax_rate: co.gst_enabled ? it.tax_rate ?? it.cur_tax_rate : null,
      hsn_code: it.hsn_code ?? it.cur_hsn,
      inclusive: it.price_inclusive_tax,
    });
  }
  if (!lines.length) throw badRequest('An invoice needs at least one line');

  const priced = priceOrder(lines, {
    gst: co.gst_enabled, discount_pct: o.order_discount_pct, discount_amount: o.order_discount_amount,
  });
  return { o, shop, lines, priced };
}

// Office: invoice a booked order. b: { order_id, lines?: [{ order_item_id,
// quantity, loose_qty, price }], supply_type?, charges? }. lines left out of
// b.lines are dropped; quantities may only go down. Returns the invoice id.
async function createFromOrder(user, b) {
  const invoiceId = await withTransaction(async tx => {
    const co = await companyFor(tx, user.company_id, true);
    if (!co.invoicing_enabled) throw conflict('Invoicing is off for this company. Turn it on in Company settings.', 'INVOICING_OFF');
    const { o, shop, lines, priced } = await orderForInvoice(tx, user, co, b.order_id,
      b.lines ? new Map(b.lines.map(l => [l.order_item_id, l])) : null);
    const date = todayIst();
    const fy = numbering.fyOf(date);
    const last = await tx.request().input('cid', sql.NVarChar(30), user.company_id).input('fy', sql.SmallInt, fy)
      .input('series', sql.NVarChar(10), numbering.OFFICE)
      .query('SELECT ISNULL(MAX(seq), 0) AS n FROM order_book.invoices WHERE company_id = @cid AND series = @series AND fy = @fy');
    const seq = last.recordset[0].n + 1;
    const { invoiceId: id } = await insertInvoice(tx, user, {
      co, shop, orderId: o.order_id, employeeId: o.employee_id,
      series: numbering.OFFICE, fy, seq, invoiceNo: numbering.format(co.invoice_prefix, fy, seq), date,
      lines, priced, charges: priceCharges(b.charges, co.gst_enabled),
      supplyType: b.supply_type ?? (shop.gstin ? 'B2B' : 'B2C'),
    });
    return id;
  });
  await audit(user, 'invoice.create', { entityId: invoiceId, newValues: { order_id: b.order_id } });
  const inv = (await (await getPool()).request().input('id', sql.Int, invoiceId).query(`SELECT i.invoice_no, i.employee_id, i.total, i.buyer_name
    FROM order_book.invoices i WHERE i.invoice_id = @id`)).recordset[0];
  if (inv.employee_id) {
    await notify({ company_id: user.company_id, to: { kind: 'employee', id: inv.employee_id }, type: 'invoice.created',
      ref_type: 'invoice', ref_id: invoiceId, title: `Invoice ${inv.invoice_no}`, body: `${inv.buyer_name ?? ''} · Rs.${Number(inv.total).toFixed(2)}` });
  }
  live.publish(user.company_id, { type: 'invoice' });
  return invoiceId;
}

async function findByClientId(requester, companyId, clientInvoiceId) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId).input('c', sql.NVarChar(64), clientInvoiceId)
    .query('SELECT invoice_id, total FROM order_book.invoices WHERE company_id = @cid AND client_invoice_id = @c');
  return r.recordset[0] || null;
}

// A van sale's number, checked: van sales on, and the SO's series for the invoice date.
async function vanNo(pool, user, b) {
  const co = await companyFor(pool, user.company_id);
  if (!co.van_sales_enabled) throw forbidden('Van sales are off for this company.', 'VAN_SALES_OFF');
  const no = numbering.parseVanNo(b.invoice_no);
  if (!no || no.series !== numbering.vanSeries(user.id) || no.fy !== numbering.fyOf(b.invoice_date)) {
    throw badRequest('The invoice number does not match your van series and the invoice date.', 'INVOICE_NO_INVALID');
  }
  return no;
}

// Van sale of the SO's own booked order at delivery (offline safe on
// client_invoice_id): that order is invoiced from its booked lines with the
// next number of their series and delivered; no second order is made, so
// the advance and the payment at delivery both stay on it. b: {
// client_invoice_id, invoice_no, invoice_date, device_id, order_id,
// client_total }. Returns as createVanSale.
async function createVanFromOrder(user, b) {
  const pool = await getPool();
  const existing = await findByClientId(pool, user.company_id, b.client_invoice_id);
  if (existing) return { invoiceId: existing.invoice_id, created: false, total: existing.total, totalMismatch: false };
  const no = await vanNo(pool, user, b);

  let result;
  try {
    result = await withTransaction(async tx => {
      const co = await companyFor(tx, user.company_id, true);
      const { o, shop, lines, priced } = await orderForInvoice(tx, user, co, b.order_id);
      if (o.employee_id !== user.id) throw notFound('Order not found');
      await assertShopFor(tx, user, o.shop_id);
      const inv = await insertInvoice(tx, user, {
        co, shop, orderId: o.order_id, employeeId: user.id,
        series: no.series, fy: no.fy, seq: no.seq, invoiceNo: b.invoice_no, date: b.invoice_date,
        lines, priced, charges: [], supplyType: shop.gstin ? 'B2B' : 'B2C',
        clientInvoiceId: b.client_invoice_id, deviceId: b.device_id, clientTotal: b.client_total,
        allowNegative: true, // offline, as createVanSale
      });
      await vanStock.sell(tx, user, inv.invoiceId, lines, b.invoice_date);
      await tx.request().input('id', sql.Int, o.order_id).input('on', sql.DateTime2, b.invoice_date)
        .query('UPDATE order_book.orders SET is_delivered = 1, delivered_on = @on WHERE order_id = @id');
      return inv;
    });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    const again = await findByClientId(pool, user.company_id, b.client_invoice_id);
    if (again) return { invoiceId: again.invoice_id, created: false, total: again.total, totalMismatch: false };
    throw conflict(`Invoice number ${b.invoice_no} is already used.`, 'INVOICE_NO_TAKEN');
  }
  const total = toRupees(result.total);
  const totalMismatch = b.client_total != null && toPaise(b.client_total) !== result.total;
  await audit(user, 'invoice.create', {
    entityId: result.invoiceId, label: b.invoice_no,
    newValues: { van_sale: true, order_id: b.order_id, total, ...(totalMismatch ? { device_total: b.client_total } : {}) },
  });
  await notify({ company_id: user.company_id, to: 'admin', type: 'invoice.van', ref_type: 'invoice', ref_id: result.invoiceId,
    title: `Van sale ${b.invoice_no}`, body: `Rs.${total.toFixed(2)} · order #${b.order_id} delivered` });
  return { invoiceId: result.invoiceId, created: true, total, totalMismatch };
}

// Van sale (offline safe). b: { client_invoice_id, invoice_no, invoice_date,
// sold_at, device_id, shop_id, items, discount_pct, discount_amount, notes,
// client_total, price_list_id, close_order_ids? }. close_order_ids: the SO's
// booked orders for this shop whose held items this sale delivered; they are
// closed with it. Returns { invoiceId, created, total, totalMismatch }.
async function createVanSale(user, b) {
  const pool = await getPool();
  const existing = await findByClientId(pool, user.company_id, b.client_invoice_id);
  if (existing) return { invoiceId: existing.invoice_id, created: false, total: existing.total, totalMismatch: false };

  const no = await vanNo(pool, user, b);

  let result;
  try {
    result = await withTransaction(async tx => {
      const lockedCo = await companyFor(tx, user.company_id, true);
      await assertShopFor(tx, user, b.shop_id);
      const shop = await shopFor(tx, user.company_id, b.shop_id);
      const { lines, cats, priced, orderDiscount, priceListId } = await orders.priceLines(tx, user, b.shop_id, b.items,
        await orders.catalogueFor(tx, user.company_id, b.items), b, { taxFromLine: true, date: b.invoice_date, priceListId: b.price_list_id });
      const orderId = await orders.insertOrder(tx, user, {
        employeeId: user.id, shopId: b.shop_id, orderDate: b.sold_at, clientOrderId: b.client_invoice_id,
        notes: b.notes, lines, cats, priced, orderDiscount, delivered: true, priceListId,
      });
      const invLines = lines.map((l, i) => ({
        ...l, product_name: cats[i].product_name, measuring_unit: cats[i].measuring_unit,
        available_unit: cats[i].available_unit, mrp: cats[i].mrp,
      }));
      const inv = await insertInvoice(tx, user, {
        co: lockedCo, shop, orderId, employeeId: user.id,
        series: no.series, fy: no.fy, seq: no.seq, invoiceNo: b.invoice_no, date: b.invoice_date,
        lines: invLines, priced, charges: [], supplyType: shop.gstin ? 'B2B' : 'B2C',
        clientInvoiceId: b.client_invoice_id, deviceId: b.device_id, clientTotal: b.client_total,
        // Offline: never refused for stock (it may go negative; GET /api/stock/low shows it).
        allowNegative: true,
      });
      // Off the seller's van too, once their van is loaded (migration 039).
      await vanStock.sell(tx, user, inv.invoiceId, invLines, b.invoice_date);
      // Held items delivered with this sale: their booked orders close. One no
      // longer open (the office invoiced it meanwhile) never refuses the sale,
      // the goods already went; the admin is told to check for a double delivery.
      const notClosed = [];
      for (const id of b.close_order_ids ?? []) {
        const c = await tx.request().input('id', sql.Int, id).input('cid', sql.NVarChar(30), user.company_id)
          .input('shop', sql.Int, b.shop_id).input('emp', sql.Int, user.id)
          .input('reason', sql.NVarChar(200), `Delivered on invoice ${b.invoice_no}`)
          .query(`UPDATE order_book.orders SET cancelled_at = SYSUTCDATETIME(), cancel_reason = @reason
                  WHERE order_id = @id AND company_id = @cid AND shop_id = @shop AND employee_id = @emp
                    AND cancelled_at IS NULL AND ISNULL(is_delivered, 0) = 0 AND invoice_id IS NULL`);
        if (c.rowsAffected[0] !== 1) notClosed.push(id);
      }
      return { ...inv, notClosed };
    });
  } catch (err) {
    if (!isDuplicate(err)) throw err;
    // Two retries of the same sale raced, or the number is already used.
    const again = await findByClientId(pool, user.company_id, b.client_invoice_id);
    if (again) return { invoiceId: again.invoice_id, created: false, total: again.total, totalMismatch: false };
    throw conflict(`Invoice number ${b.invoice_no} is already used.`, 'INVOICE_NO_TAKEN');
  }
  const total = toRupees(result.total);
  const totalMismatch = b.client_total != null && toPaise(b.client_total) !== result.total;
  const closes = b.close_order_ids ?? [];
  await audit(user, 'invoice.create', {
    entityId: result.invoiceId, label: b.invoice_no,
    newValues: {
      van_sale: true, total, ...(totalMismatch ? { device_total: b.client_total } : {}),
      ...(closes.length ? { closed_orders: closes.filter(id => !result.notClosed.includes(id)), not_closed: result.notClosed } : {}),
    },
  });
  await notify({ company_id: user.company_id, to: 'admin', type: 'invoice.van', ref_type: 'invoice', ref_id: result.invoiceId,
    title: `Van sale ${b.invoice_no}`,
    body: `Rs.${total.toFixed(2)}${totalMismatch ? ' (the phone printed a different total)' : ''}${result.notClosed.length
      ? ` · held order ${result.notClosed.map(id => `#${id}`).join(', ')} was already invoiced or closed: check for a double delivery` : ''}` });
  return { invoiceId: result.invoiceId, created: true, total, totalMismatch };
}

// The van series for this SO's phone: binds it on first use (one phone per
// series). Returns { series, fy, last_seq }; the device numbers from last_seq + 1.
async function series(user, deviceId) {
  const pool = await getPool();
  const bound = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, user.id)
    .input('dev', sql.NVarChar(64), deviceId).query(`
      IF NOT EXISTS (SELECT 1 FROM order_book.invoice_series WHERE company_id = @cid AND employee_id = @emp)
          INSERT INTO order_book.invoice_series (company_id, employee_id, device_id) VALUES (@cid, @emp, @dev);
      SELECT device_id FROM order_book.invoice_series WHERE company_id = @cid AND employee_id = @emp;`);
  if (bound.recordset[0].device_id !== deviceId) {
    throw forbidden('Bill and receipt numbers on this account are tied to another phone. Choose "Use this phone" '
      + 'when the app asks, or ask your admin to release it.', 'SERIES_OTHER_DEVICE');
  }
  const fy = numbering.fyOf(todayIst());
  const lastOf = async (kind, table) => {
    const s = numbering.deviceSeries(kind, user.id);
    const last = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('s', sql.NVarChar(10), s)
      .input('fy', sql.SmallInt, fy)
      .query(`SELECT ISNULL(MAX(seq), 0) AS n FROM ${table} WHERE company_id = @cid AND series = @s AND fy = @fy`);
    return { series: s, fy, last_seq: last.recordset[0].n };
  };
  // The phone's receipt and credit-note series ride on the same binding (Phase 4).
  return {
    ...(await lastOf('invoice', 'order_book.invoices')),
    receipts: await lastOf('receipt', 'order_book.shop_receipts'),
    credit_notes: await lastOf('credit_note', 'order_book.credit_notes'),
  };
}

// The next office number of a kind in this FY. Call inside a transaction
// that has locked the company row (companyFor(tx, cid, true)).
async function nextOfficeSeq(tx, companyId, table, fy) {
  const last = await tx.request().input('cid', sql.NVarChar(30), companyId).input('fy', sql.SmallInt, fy)
    .input('series', sql.NVarChar(10), numbering.OFFICE)
    .query(`SELECT ISNULL(MAX(seq), 0) AS n FROM ${table} WHERE company_id = @cid AND series = @series AND fy = @fy`);
  return last.recordset[0].n + 1;
}

// Admin: frees an SO's van series for another phone (a new or lost phone).
async function releaseSeries(user, employeeId) {
  const pool = await getPool();
  await assertOwned(pool, 'employee', employeeId, user.company_id, 'employee');
  await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, employeeId)
    .query('DELETE FROM order_book.invoice_series WHERE company_id = @cid AND employee_id = @emp');
  await audit(user, 'invoice.series_release', { entityId: employeeId });
}

// A field user moves their own series to this phone (a new phone, or the app
// reinstalled), confirming on the phone, as the admin's release asks, that
// the old one has synced. The admins are told, as for a release they'd make.
async function claimSeries(user, deviceId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('emp', sql.Int, user.id)
    .input('dev', sql.NVarChar(64), deviceId).query(`
      UPDATE order_book.invoice_series SET device_id = @dev, bound_at = SYSUTCDATETIME()
      WHERE company_id = @cid AND employee_id = @emp AND device_id <> @dev;
      IF NOT EXISTS (SELECT 1 FROM order_book.invoice_series WHERE company_id = @cid AND employee_id = @emp)
          INSERT INTO order_book.invoice_series (company_id, employee_id, device_id) VALUES (@cid, @emp, @dev);
      SELECT emp_name FROM dbo.employee_login WHERE emp_id = @emp;`);
  const name = r.recordset[0]?.emp_name;
  await audit(user, 'invoice.series_release', { entityId: user.id, newValues: { moved_to_device: deviceId } });
  await notify({ company_id: user.company_id, to: 'admin', type: 'series.moved', ref_type: 'employee', ref_id: user.id,
    title: `${name ?? 'A field user'} moved bill numbers to another phone`,
    body: 'If the old phone still had unsynced van sales or payments, their numbers may repeat: check Needs attention.' });
}

const LIST_SQL = `
  SELECT i.invoice_id, i.invoice_no, i.invoice_date, i.shop_id, s.shop_name, i.order_id, i.employee_id, e.emp_name,
         s.region_id, i.supply_type, i.is_interstate, i.gst_applied, i.taxable_amount, i.cgst, i.sgst, i.igst,
         i.total, i.client_total, i.status, i.cancel_reason, i.printed_at, i.created_at
  FROM order_book.invoices i
  LEFT JOIN dbo.shop_details s ON s.shop_id = i.shop_id
  LEFT JOIN dbo.employee_login e ON e.emp_id = i.employee_id`;

// q: { from, to, shop_id, employee_id, region_id, status, search, limit, offset }.
// Employees see their own. Newest first; no limit: the newest 1000 (apps
// from before paging). RECOMPILE: a plan per filter set, so the one given
// can use its index instead of a plan built for "any filter may be null".
// ponytail: offset paging; a row can shift a page when invoices land
// meanwhile (the app dedupes by id). Keyset paging if that bites.
async function list(user, q) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : q.employee_id ?? null)
    .input('from', sql.Date, q.from ?? null).input('to', sql.Date, q.to ?? null)
    .input('shop', sql.Int, q.shop_id ?? null).input('region', sql.Int, q.region_id ?? null)
    .input('status', sql.NVarChar(10), q.status ?? null)
    .input('q', sql.NVarChar(210), contains(q.search))
    .input('off', sql.Int, q.offset ?? 0).input('lim', sql.Int, q.limit ?? 1000)
    .query(`${LIST_SQL}
            WHERE i.company_id = @cid AND (@emp IS NULL OR i.employee_id = @emp)
              AND (@from IS NULL OR i.invoice_date >= @from) AND (@to IS NULL OR i.invoice_date <= @to)
              AND (@shop IS NULL OR i.shop_id = @shop) AND (@region IS NULL OR s.region_id = @region)
              AND (@status IS NULL OR i.status = @status)
              AND (@q IS NULL OR i.invoice_no LIKE @q OR s.shop_name LIKE @q)
            ORDER BY i.invoice_date DESC, i.invoice_id DESC
            OFFSET @off ROWS FETCH NEXT @lim ROWS ONLY
            OPTION (RECOMPILE)`);
  return r.recordset;
}

// An invoice's lines, with the scheme that gave each (a price-0 line: "Offer: <name>", else "Free").
const ITEMS_SQL = `SELECT ii.*, sc.name AS scheme_name FROM order_book.invoice_items ii
  LEFT JOIN order_book.schemes sc ON sc.scheme_id = ii.scheme_id`;

// One invoice with its lines and what printing needs (company and buyer), and
// the payments taken for its order (receipts naming its client_order_id;
// migration 035), for what is still due.
// One batch, one round trip: the lines and payments only come back when the
// header (which carries the company/employee scope) matched.
async function get(user, invoiceId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, invoiceId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .query(`DECLARE @found INT, @co NVARCHAR(64);
            SELECT @found = i.invoice_id, @co = o.client_order_id
            FROM order_book.invoices i LEFT JOIN order_book.orders o ON o.order_id = i.order_id
            WHERE i.invoice_id = @id AND i.company_id = @cid AND (@emp IS NULL OR i.employee_id = @emp);
            SELECT i.*, s.owner_name, s.mobile_no AS buyer_mobile, s.whatsapp_no AS buyer_whatsapp, e.emp_name, @co AS client_order_id
            FROM order_book.invoices i
            LEFT JOIN dbo.shop_details s ON s.shop_id = i.shop_id
            LEFT JOIN dbo.employee_login e ON e.emp_id = i.employee_id
            WHERE i.invoice_id = @found;
            ${ITEMS_SQL} WHERE ii.invoice_id = @found ORDER BY ii.invoice_item_id;
            SELECT r.receipt_id, r.receipt_no, r.receipt_date, r.shop_id, r.total, r.status,
              (SELECT t.mode, t.amount, t.reference, t.cheque_date FROM order_book.shop_receipt_tenders t
               WHERE t.receipt_id = r.receipt_id ORDER BY t.tender_id FOR JSON PATH) AS tenders
            FROM order_book.shop_receipts r
            WHERE @co IS NOT NULL AND r.company_id = @cid AND r.client_order_id = @co AND r.status = 'active'
            ORDER BY r.receipt_id;`);
  const [head, items, pays] = r.recordsets;
  const inv = head[0];
  if (!inv) throw notFound('Invoice not found');
  const payments = pays.map(p => ({ ...p, tenders: p.tenders ? JSON.parse(p.tenders) : [] }));
  return { ...inv, charges: inv.charges ? JSON.parse(inv.charges) : [], items, payments };
}

// Admin. Keeps the number; the order can be invoiced again. A van sale's order
// (created with the invoice) is cancelled with it. The stock it took comes
// back. An invoice with goods returned against it needs those credit notes
// cancelled first, or the returned goods would come back twice.
async function cancel(user, invoiceId, reason) {
  await withTransaction(async tx => {
    const cns = await tx.request().input('id', sql.Int, invoiceId).input('cid', sql.NVarChar(30), user.company_id)
      .query("SELECT TOP 1 cn_no FROM order_book.credit_notes WHERE invoice_id = @id AND company_id = @cid AND status = 'active'");
    if (cns.recordset[0]) {
      throw conflict(`Cancel credit note ${cns.recordset[0].cn_no} first: goods were returned against this invoice.`, 'INVOICE_HAS_RETURNS');
    }
    const r = await tx.request().input('id', sql.Int, invoiceId).input('cid', sql.NVarChar(30), user.company_id)
      .input('reason', sql.NVarChar(200), reason).query(`
        UPDATE order_book.invoices SET status = 'cancelled', cancelled_at = SYSUTCDATETIME(), cancel_reason = @reason
        OUTPUT inserted.order_id, inserted.client_invoice_id
        WHERE invoice_id = @id AND company_id = @cid AND status = 'active'`);
    const inv = r.recordset[0];
    if (!inv) throw notFound('Invoice not found or already cancelled');
    await tx.request().input('order', sql.Int, inv.order_id).input('reason', sql.NVarChar(200), reason)
      .input('van', sql.Bit, inv.client_invoice_id ? 1 : 0).query(`
        UPDATE order_book.orders SET invoice_id = NULL,
          cancelled_at = CASE WHEN @van = 1 THEN SYSUTCDATETIME() ELSE cancelled_at END,
          cancel_reason = CASE WHEN @van = 1 THEN @reason ELSE cancel_reason END
        WHERE order_id = @order`);
    await stock.putBackAll(tx, user, 'invoice', invoiceId);
    await vanStock.reverse(tx, user, 'invoice', invoiceId);
  });
  await audit(user, 'invoice.cancel', { entityId: invoiceId, newValues: { reason } });
}

// The public page's data (GET /i/:token): one invoice by its random token,
// with its company; nothing else is reachable from it. Null when unknown.
async function byToken(token) {
  const pool = await getPool();
  const r = await pool.request().input('t', sql.Char(16), token).query(`
    SELECT i.*, s.mobile_no AS buyer_mobile, s.shop_name,
           c.company_name, c.address AS co_address, c.gstin_no, c.phone, c.fssai_no, c.logo_url, c.print_settings,
           c.gst_enabled AS co_gst_enabled
    FROM order_book.invoices i
    JOIN order_book.company c ON c.company_id = i.company_id
    LEFT JOIN dbo.shop_details s ON s.shop_id = i.shop_id
    WHERE i.receipt_token = @t`);
  const row = r.recordset[0];
  if (!row) return null;
  const items = await pool.request().input('id', sql.Int, row.invoice_id)
    .query(`${ITEMS_SQL} WHERE ii.invoice_id = @id ORDER BY ii.invoice_item_id`);
  return {
    inv: { ...row, charges: row.charges ? JSON.parse(row.charges) : [], items: items.recordset },
    co: {
      company_id: row.company_id, company_name: row.company_name, address: row.co_address, gstin_no: row.gstin_no,
      phone: row.phone, fssai_no: row.fssai_no, logo_url: row.logo_url, print_settings: row.print_settings,
      gst_enabled: row.co_gst_enabled,
    },
  };
}

async function markPrinted(user, invoiceId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, invoiceId).input('cid', sql.NVarChar(30), user.company_id)
    .input('emp', sql.Int, user.kind === 'employee' ? user.id : null)
    .query(`UPDATE order_book.invoices SET printed_at = COALESCE(printed_at, SYSUTCDATETIME())
            WHERE invoice_id = @id AND company_id = @cid AND (@emp IS NULL OR employee_id = @emp)`);
  if (r.rowsAffected[0] !== 1) throw notFound('Invoice not found');
}

module.exports = {
  createFromOrder, createVanSale, createVanFromOrder, series, releaseSeries, claimSeries, list, get, cancel, markPrinted, receiptToken, byToken,
  companyFor, shopFor, nextOfficeSeq, isDuplicate, todayIst, units,
};
