// GST returns (FEATURE_PLAN.md Phase 6): reads one month's documents for the
// pure builders in src/lib/gstReports.js.
const { sql, getPool } = require('../db');
const { conflict } = require('../lib/errors');
const { buildPack, reconcile2b } = require('../lib/gstReports');

// 'YYYY-MM' -> [first day, first day of the next month).
function monthRange(month) {
  const [y, m] = month.split('-').map(Number);
  const next = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
  return [`${month}-01`, next];
}


async function company(pool, companyId) {
  const co = (await pool.request().input('cid', sql.NVarChar(30), companyId)
    .query('SELECT company_name, gstin_no, gst_enabled FROM order_book.company WHERE company_id = @cid')).recordset[0];
  if (!co.gst_enabled || !co.gstin_no) throw conflict('GST is off for this company.', 'GST_OFF');
  return co;
}

async function purchasesOf(pool, companyId, from, to) {
  const bills = (await pool.request().input('cid', sql.NVarChar(30), companyId).input('from', sql.Date, from).input('to', sql.Date, to)
    .query(`SELECT purchase_id, bill_no, bill_date, supplier_name, supplier_gstin, supplier_state, taxable_amount, cgst, sgst, igst,
                   total, itc_eligible
            FROM order_book.purchase_bills
            WHERE company_id = @cid AND deleted_at IS NULL AND bill_date >= @from AND bill_date < @to`)).recordset;
  const items = (await pool.request().input('cid', sql.NVarChar(30), companyId).input('from', sql.Date, from).input('to', sql.Date, to)
    .query(`SELECT pi.purchase_id, pi.tax_rate, pi.taxable_amount FROM order_book.purchase_bill_items pi
            JOIN order_book.purchase_bills pb ON pb.purchase_id = pi.purchase_id
            WHERE pb.company_id = @cid AND pb.deleted_at IS NULL AND pb.bill_date >= @from AND pb.bill_date < @to`)).recordset;
  return bills.map(b => ({ ...b, lines: items.filter(i => i.purchase_id === b.purchase_id) }));
}

// The whole month: GSTR-1, GSTR-3B working, cross-checks, issues, portal JSON.
async function pack(user, month) {
  const pool = await getPool();
  const co = await company(pool, user.company_id);
  const [from, to] = monthRange(month);
  const req = () => pool.request().input('cid', sql.NVarChar(30), user.company_id).input('from', sql.Date, from).input('to', sql.Date, to);

  const invoices = (await req().query(`
    SELECT invoice_id, invoice_no, invoice_date, buyer_name, buyer_address, buyer_gstin, supply_type, place_of_supply,
           total, charges, status
    FROM order_book.invoices WHERE company_id = @cid AND invoice_date >= @from AND invoice_date < @to`)).recordset;
  const invItems = (await req().query(`
    SELECT ii.invoice_id, ii.product_name, ii.hsn_code, ii.measuring_unit, ii.tax_rate, ii.taxable_amount, ii.tax_amount,
           CASE WHEN ii.qty_per_box > 0 THEN ii.quantity * ii.qty_per_box + ii.loose_qty ELSE ii.quantity END AS pieces
    FROM order_book.invoice_items ii JOIN order_book.invoices i ON i.invoice_id = ii.invoice_id
    WHERE i.company_id = @cid AND i.status = 'active' AND i.invoice_date >= @from AND i.invoice_date < @to`)).recordset;

  const cns = (await req().query(`
    SELECT c.cn_id, c.cn_no, c.cn_date, c.total, i.buyer_name, i.buyer_address, i.buyer_gstin, i.supply_type, i.place_of_supply
    FROM order_book.credit_notes c JOIN order_book.invoices i ON i.invoice_id = c.invoice_id
    WHERE c.company_id = @cid AND c.status = 'active' AND c.cn_date >= @from AND c.cn_date < @to`)).recordset;
  const cnItems = (await req().query(`
    SELECT ci.cn_id, ii.product_name, ii.hsn_code, ii.measuring_unit, ii.tax_rate, ci.taxable_amount, ci.tax_amount,
           CASE WHEN ii.qty_per_box > 0 THEN ci.quantity * ii.qty_per_box + ci.loose_qty ELSE ci.quantity END AS pieces
    FROM order_book.credit_note_items ci
    JOIN order_book.credit_notes c ON c.cn_id = ci.cn_id JOIN order_book.invoice_items ii ON ii.invoice_item_id = ci.invoice_item_id
    WHERE c.company_id = @cid AND c.status = 'active' AND c.cn_date >= @from AND c.cn_date < @to`)).recordset;

  const active = invoices.filter(i => i.status === 'active');
  return buildPack({
    business: { name: co.company_name, gstin: co.gstin_no },
    month,
    invoices: active.map(i => ({
      ...i, charges: i.charges ? JSON.parse(i.charges) : [], lines: invItems.filter(l => l.invoice_id === i.invoice_id),
    })),
    cancelled: invoices.filter(i => i.status === 'cancelled'),
    creditNotes: cns.map(c => ({ ...c, lines: cnItems.filter(l => l.cn_id === c.cn_id) })),
    purchases: await purchasesOf(pool, user.company_id, from, to),
  });
}

// The month's purchases against the GSTR-2B JSON downloaded from the portal.
async function gstr2b(user, month, portalJson) {
  const pool = await getPool();
  await company(pool, user.company_id);
  const [from, to] = monthRange(month);
  return reconcile2b(portalJson, await purchasesOf(pool, user.company_id, from, to));
}

module.exports = { pack, gstr2b, monthRange };
