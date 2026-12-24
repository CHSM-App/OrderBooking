// Public document pages, opened from a shared link (FEATURE_PLAN Phase 3).
// No auth: the 16-character random token is the key, and a page shows only
// its own document. ?p=a4|a5 picks the paper. /i is an invoice, /r a receipt,
// /cn a credit note, /q a quotation; /s is a shop's ordering link (Phase 8).
const fs = require('fs/promises');
const path = require('path');
const express = require('express');
const { sql, getPool } = require('../db');
const invoices = require('../services/invoices');
const receipts = require('../services/receipts');
const creditNotes = require('../services/creditNotes');
const quotations = require('../services/quotations');
const portal = require('../services/portal');
const printSettings = require('../lib/printSettings');
const uploads = require('../lib/uploads');
const { renderInvoice, renderReceipt, renderCreditNote, renderQuotation, PAGES } = require('../lib/invoiceHtml');
const limits = require('../middleware/limits');
const { pageNotFound } = require('../middleware/http');

const router = express.Router();
const TOKEN_RE = /^[A-Za-z0-9]{16}$/;
const MIME = { '.png': 'image/png', '.jpg': 'image/jpeg' };

// The logo is an authenticated upload; the page inlines it as a data: URI.
async function logoDataUri(logoUrl) {
  const m = /\/api\/files\/logos\/([^/]+)\/([^/?#]+)$/.exec(logoUrl || '');
  const file = m && uploads.resolve('logos', decodeURIComponent(m[1]), m[2]);
  if (!file || !MIME[path.extname(file)]) return null;
  try {
    return `data:${MIME[path.extname(file)]};base64,${(await fs.readFile(file)).toString('base64')}`;
  } catch {
    return null;
  }
}

async function companyOf(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT company_id, company_name, address, gstin_no, phone, fssai_no, logo_url, print_settings, gst_enabled
    FROM order_book.company WHERE company_id = @cid`);
  return r.recordset[0];
}

// One page per document kind: load(token) -> { doc, co } or null; render(paper, doc, co, logo) -> HTML.
function page(prefix, load, render) {
  router.get(`/${prefix}/:token`, limits.publicDoc, async (req, res) => {
    if (!TOKEN_RE.test(req.params.token)) return pageNotFound(req, res);
    const found = await load(req.params.token);
    if (!found) return pageNotFound(req, res);
    const co = { ...found.co, print_settings: printSettings.parse(found.co.print_settings) };
    const paper = PAGES[req.query.p] ? req.query.p : co.print_settings.default_paper;
    const logo = co.print_settings.show_logo ? await logoDataUri(co.logo_url) : null;
    res.set('Cache-Control', 'private, no-store');
    res.type('html').send(render(paper, found.doc, co, logo));
  });
}

page('i', async t => {
  const f = await invoices.byToken(t);
  return f && { doc: f.inv, co: f.co };
}, (paper, inv, co, logo) => renderInvoice({ paper, inv, co, logo }));

page('r', async t => {
  const rc = await receipts.byToken(t);
  return rc && { doc: rc, co: await companyOf(rc.company_id) };
}, (paper, rc, co, logo) => renderReceipt({ paper, rc, co, logo }));

page('cn', async t => {
  const cn = await creditNotes.byToken(t);
  return cn && { doc: cn, co: await companyOf(cn.company_id) };
}, (paper, cn, co, logo) => renderCreditNote({ paper, cn, co, logo }));

page('q', async t => {
  const q = await quotations.byToken(t);
  return q && { doc: q, co: await companyOf(q.company_id) };
}, (paper, q, co, logo) => renderQuotation({ paper, q, co, logo }));

// The ordering page (public/portal.html and portal.js): it signs in with an
// OTP to the shop's mobile and talks to /api/portal.
const PORTAL_PAGE = path.join(__dirname, '..', '..', 'public', 'portal.html');
router.get('/s/:token', limits.publicDoc, async (req, res) => {
  if (!(await portal.resolve(req.params.token))) return pageNotFound(req, res);
  res.set('Cache-Control', 'private, no-store');
  res.sendFile(PORTAL_PAGE);
});

module.exports = router;
