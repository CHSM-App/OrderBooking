const express = require('express');
const settings = require('../services/settings');
const uploads = require('../lib/uploads');
const limits = require('../middleware/limits');
const { requireRole } = require('../middleware/auth');
const { badRequest } = require('../lib/errors');
const v = require('../lib/validate');

const router = express.Router();

const SWITCHES = ['gst_enabled', 'invoicing_enabled', 'van_sales_enabled', 'inventory_enabled',
  'batch_tracking_enabled', 'round_off_enabled', 'staff_can_edit_price', 'portal_enabled'];
const UPI_RE = /^[a-zA-Z0-9._-]{2,64}@[a-zA-Z][a-zA-Z0-9.]{1,30}$/;

const bool = (val, name) => (val === undefined || typeof val === 'boolean' ? null : `${name} must be true or false`);
// For PUT: a key left out keeps its value, blank clears it (except the name).
const text = val => (val === undefined ? undefined : v.blankToNull(val));
const upper = val => text(val)?.toUpperCase() ?? text(val);

// Everyone in the company reads it (the app caches it for offline use).
router.get('/', async (req, res) => {
  res.json(await settings.get(req.user.company_id));
});

router.put('/', requireRole('admin'), async (req, res) => {
  const b = req.body;
  v.assert(
    b.company_name !== undefined && v.isBlank(b.company_name) && 'company_name is required',
    v.str(b.company_name, 'company_name', { max: 100 }),
    v.str(b.address, 'address', { max: 250 }),
    v.str(b.gstin_no, 'gstin_no', { max: 15 }),
    v.str(b.state_code, 'state_code', { pattern: /^\d{2}$/, patternMsg: 'state_code must be 2 digits' }),
    v.str(b.phone, 'phone', { pattern: /^[0-9 +-]{6,15}$/, patternMsg: 'phone must be 6–15 digits' }),
    v.email(b.email, 'email'),
    v.str(b.fssai_no, 'fssai_no', { pattern: /^\d{14}$/, patternMsg: 'FSSAI number must be 14 digits' }),
    v.str(b.upi_id, 'upi_id', { pattern: UPI_RE, patternMsg: 'Invalid UPI ID (e.g. shopname@okhdfcbank)' }),
    v.str(b.invoice_prefix, 'invoice_prefix', { pattern: /^[A-Za-z0-9]{1,6}$/, patternMsg: 'Invoice prefix must be 1–6 letters or digits' }),
    b.invoice_prefix !== undefined && v.isBlank(b.invoice_prefix) && 'invoice_prefix is required',
    v.num(b.ta_rate_per_km, 'ta_rate_per_km', { min: 0, max: 9999.99, decimals: 2 }),
    // Order approval (Phase 9): set to turn it on; blank turns it off.
    v.money(b.approval_over_amount, 'approval_over_amount', { min: 1 }),
    ...SWITCHES.map(k => bool(b[k], k)),
  );
  const input = {
    company_name: text(b.company_name),
    address: text(b.address),
    gstin_no: upper(b.gstin_no),
    state_code: text(b.state_code),
    phone: text(b.phone),
    email: text(b.email),
    fssai_no: text(b.fssai_no),
    upi_id: text(b.upi_id),
    invoice_prefix: upper(b.invoice_prefix),
    ta_rate_per_km: b.ta_rate_per_km === undefined ? undefined : (v.isBlank(b.ta_rate_per_km) ? null : Number(b.ta_rate_per_km)),
    approval_over_amount: b.approval_over_amount === undefined ? undefined
      : (v.isBlank(b.approval_over_amount) ? null : Number(b.approval_over_amount)),
    print_settings: b.print_settings,
  };
  for (const k of SWITCHES) input[k] = b[k];
  res.json(await settings.update(req.user, input));
});

// Multipart, field "image" (JPG/PNG), as the other uploads.
router.put('/logo', requireRole('admin'), limits.upload, uploads.single('logos'), async (req, res) => {
  try {
    if (!req.file) throw badRequest('No file uploaded');
    await uploads.verifyStored(req.file);
    const url = uploads.urlFor('logos', req.user.company_id, req.file.filename);
    await settings.setLogo(req.user, url);
    res.json({ success: true, logo_url: url });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

module.exports = router;
