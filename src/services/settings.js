// Company profile and feature switches (order_book.company, migration 015).
// GET for everyone in the company: the app caches it and every screen reads
// its switches from it. Changes are the owner's, like the company details in
// PUT /api/admins/me. The switch dependencies are also CHECK constraints in
// migration 015; here they get readable messages.
const { sql, getPool, withTransaction } = require('../db');
const { badRequest, forbidden, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { STATES, gstinValid, stateOfGstin } = require('../lib/gst');
const printSettings = require('../lib/printSettings');

const SWITCHES = ['gst_enabled', 'invoicing_enabled', 'van_sales_enabled', 'inventory_enabled',
  'batch_tracking_enabled', 'round_off_enabled', 'staff_can_edit_price', 'portal_enabled'];
const PROFILE = ['company_name', 'address', 'gstin_no', 'state_code', 'phone', 'email', 'fssai_no', 'upi_id',
  'invoice_prefix', 'ta_rate_per_km', 'approval_over_amount'];
// The plan (migration 028) is read here and set only by the superadmin.
const PLAN = ['[plan]', 'max_field_staff', 'trial_ends_at', 'allow_van_sales', 'allow_ai_scan'];
const COLUMNS = ['company_id', ...PROFILE, ...SWITCHES, 'logo_url', 'print_settings', ...PLAN];

async function read(requester, companyId, lock = false) {
  const r = await requester.request().input('cid', sql.NVarChar(30), companyId)
    .query(`SELECT ${COLUMNS.join(', ')} FROM order_book.company ${lock ? 'WITH (UPDLOCK, ROWLOCK)' : ''} WHERE company_id = @cid`);
  if (!r.recordset[0]) throw notFound('Company not found');
  return r.recordset[0];
}

const shape = row => ({ ...row, print_settings: printSettings.parse(row.print_settings) });

async function get(companyId) {
  return shape(await read(await getPool(), companyId));
}

// input: validated by the route; keys left out keep their value.
async function update(user, input) {
  if (!user.is_owner) throw forbidden('Only the owner can change company settings.');
  const { before, after } = await withTransaction(async tx => {
    const cur = await read(tx, user.company_id, true);
    const next = { ...cur };
    for (const k of [...PROFILE, ...SWITCHES]) if (input[k] !== undefined) next[k] = input[k];

    // A GSTIN is checked when it is being set or GST is on; an old, never
    // checked GSTIN must not block saving unrelated settings.
    if (next.gstin_no && (input.gstin_no !== undefined || next.gst_enabled)) {
      if (!gstinValid(next.gstin_no)) throw badRequest('Invalid GSTIN. Check the 15 characters.', 'GSTIN_INVALID');
      next.state_code = stateOfGstin(next.gstin_no);
    }
    if (next.state_code && !STATES[next.state_code]) throw badRequest('Unknown state code');
    if (next.gst_enabled && !next.gstin_no) throw badRequest('Enter the company GSTIN to turn GST on.', 'GST_NEEDS_GSTIN');
    if (next.van_sales_enabled && !next.invoicing_enabled) throw badRequest('Turn invoicing on before van sales.', 'VAN_NEEDS_INVOICING');
    if (next.van_sales_enabled && !cur.van_sales_enabled && !cur.allow_van_sales) {
      throw forbidden('Van sales are not part of your plan. Contact support to add them.', 'PLAN_NO_VAN_SALES');
    }
    if (next.batch_tracking_enabled && !next.inventory_enabled) throw badRequest('Turn stock on before batch tracking.', 'BATCHES_NEED_INVENTORY');

    if (input.print_settings !== undefined) {
      const ps = printSettings.normalize(input.print_settings);
      if (ps.error) throw badRequest(ps.error);
      next.print_settings = ps.value;
    }
    if (printSettings.parse(next.print_settings).show_upi_qr && !next.upi_id) {
      throw badRequest('Enter a UPI ID to print the payment QR.');
    }

    await tx.request()
      .input('cid', sql.NVarChar(30), user.company_id)
      .input('company_name', sql.NVarChar(100), next.company_name).input('address', sql.NVarChar(250), next.address)
      .input('gstin_no', sql.NVarChar(20), next.gstin_no).input('state_code', sql.Char(2), next.state_code)
      .input('phone', sql.NVarChar(15), next.phone).input('email', sql.NVarChar(100), next.email)
      .input('fssai_no', sql.NVarChar(14), next.fssai_no).input('upi_id', sql.NVarChar(64), next.upi_id)
      .input('invoice_prefix', sql.NVarChar(6), next.invoice_prefix).input('ta_rate_per_km', sql.Decimal(6, 2), next.ta_rate_per_km)
      .input('approval_over_amount', sql.Decimal(12, 2), next.approval_over_amount)
      .input('gst_enabled', sql.Bit, next.gst_enabled).input('invoicing_enabled', sql.Bit, next.invoicing_enabled)
      .input('van_sales_enabled', sql.Bit, next.van_sales_enabled).input('inventory_enabled', sql.Bit, next.inventory_enabled)
      .input('batch_tracking_enabled', sql.Bit, next.batch_tracking_enabled).input('round_off_enabled', sql.Bit, next.round_off_enabled)
      .input('staff_can_edit_price', sql.Bit, next.staff_can_edit_price).input('portal_enabled', sql.Bit, next.portal_enabled)
      .input('print_settings', sql.NVarChar(sql.MAX), next.print_settings)
      .query(`UPDATE order_book.company SET
                company_name = @company_name, address = @address, gstin_no = @gstin_no, state_code = @state_code,
                phone = @phone, email = @email, fssai_no = @fssai_no, upi_id = @upi_id,
                invoice_prefix = @invoice_prefix, ta_rate_per_km = @ta_rate_per_km, approval_over_amount = @approval_over_amount,
                gst_enabled = @gst_enabled, invoicing_enabled = @invoicing_enabled, van_sales_enabled = @van_sales_enabled,
                inventory_enabled = @inventory_enabled, batch_tracking_enabled = @batch_tracking_enabled,
                round_off_enabled = @round_off_enabled, staff_can_edit_price = @staff_can_edit_price,
                portal_enabled = @portal_enabled,
                print_settings = @print_settings
              WHERE company_id = @cid`);
    return { before: cur, after: next };
  });

  const changed = Object.keys(after).filter(k => String(after[k]) !== String(before[k]));
  if (changed.length) {
    await audit(user, 'settings.update', {
      entityId: user.company_id,
      oldValues: Object.fromEntries(changed.map(k => [k, before[k]])),
      newValues: Object.fromEntries(changed.map(k => [k, after[k]])),
    });
  }
  return shape(after);
}

async function setLogo(user, url) {
  if (!user.is_owner) throw forbidden('Only the owner can change company settings.');
  const pool = await getPool();
  await pool.request().input('cid', sql.NVarChar(30), user.company_id).input('url', sql.NVarChar(500), url)
    .query('UPDATE order_book.company SET logo_url = @url WHERE company_id = @cid');
  await audit(user, 'settings.logo', { entityId: user.company_id, newValues: { logo_url: url } });
}

module.exports = { get, update, setLogo };
