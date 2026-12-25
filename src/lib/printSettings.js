// What prints on invoices and the other documents: company.print_settings
// (migration 015), JSON text. The only place that knows the shape;
// frontend/lib/domain/models/company_settings.dart mirrors it.
// Ported from Billing Software backend/src/billSettings.js, trimmed to the
// A4/A5 documents. NULL (every company until its owner saves Print settings)
// means the defaults.

const FLAGS = {
  show_logo: true,
  show_bank: false,
  // A UPI QR for company.upi_id with the amount filled in.
  show_upi_qr: false,
  show_hsn_summary: true,
  show_mrp: false,
  show_signature: true,
  show_terms: true,
};
const PAPERS = ['a4', 'a5'];
const TERMS_MAX = 500;
const BANK_MAX = { account_name: 100, account_no: 20, bank_name: 100, branch: 100, ifsc: 11 };

const IFSC_RE = /^[A-Z]{4}0[A-Z0-9]{6}$/;
const ACCOUNT_NO_RE = /^[0-9]{6,20}$/;

function defaults() {
  const bank = {};
  for (const k of Object.keys(BANK_MAX)) bank[k] = '';
  return { default_paper: 'a4', ...FLAGS, terms_text: '', bank };
}

// Column text -> full settings object. Never throws; bad JSON = defaults.
function parse(text) {
  const out = defaults();
  let raw;
  try { raw = text ? JSON.parse(text) : null; } catch { raw = null; }
  if (!raw || typeof raw !== 'object') return out;
  if (PAPERS.includes(raw.default_paper)) out.default_paper = raw.default_paper;
  for (const k of Object.keys(FLAGS)) if (typeof raw[k] === 'boolean') out[k] = raw[k];
  if (typeof raw.terms_text === 'string') out.terms_text = raw.terms_text;
  const bank = raw.bank && typeof raw.bank === 'object' ? raw.bank : {};
  for (const k of Object.keys(BANK_MAX)) if (typeof bank[k] === 'string') out.bank[k] = bank[k];
  return out;
}

// Validates a settings object from PUT /api/settings. Returns { value } (the
// JSON text for the column) or { error } (a 400 message). Unknown keys are dropped.
function normalize(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return { error: 'print_settings must be an object' };
  const out = defaults();
  if (input.default_paper !== undefined) {
    if (!PAPERS.includes(input.default_paper)) return { error: 'print_settings.default_paper must be a4 or a5' };
    out.default_paper = input.default_paper;
  }
  for (const k of Object.keys(FLAGS)) {
    if (input[k] === undefined) continue;
    if (typeof input[k] !== 'boolean') return { error: `print_settings.${k} must be true or false` };
    out[k] = input[k];
  }
  if (input.terms_text != null) {
    if (typeof input.terms_text !== 'string') return { error: 'print_settings.terms_text must be text' };
    out.terms_text = input.terms_text.trim();
    if (out.terms_text.length > TERMS_MAX) return { error: `Terms must be ${TERMS_MAX} characters or less` };
  }
  const bank = input.bank ?? {};
  if (typeof bank !== 'object' || Array.isArray(bank)) return { error: 'print_settings.bank must be an object' };
  for (const [k, max] of Object.entries(BANK_MAX)) {
    const v = bank[k];
    if (v === undefined || v === null) continue;
    if (typeof v !== 'string') return { error: `print_settings.bank.${k} must be text` };
    const t = v.trim();
    if (t.length > max) return { error: `Bank ${k.replace('_', ' ')} must be ${max} characters or less` };
    out.bank[k] = t;
  }
  out.bank.account_no = out.bank.account_no.replace(/\s/g, '');
  out.bank.ifsc = out.bank.ifsc.toUpperCase();
  if (out.bank.account_no && !ACCOUNT_NO_RE.test(out.bank.account_no)) return { error: 'Account number must be 6–20 digits' };
  if (out.bank.ifsc && !IFSC_RE.test(out.bank.ifsc)) return { error: 'Invalid IFSC code (e.g. SBIN0001234)' };
  return { value: JSON.stringify(out) };
}

module.exports = { parse, normalize, defaults };
