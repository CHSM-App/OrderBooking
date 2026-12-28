// The public invoice page (GET /i/:token): an HTML twin of the app's printed
// invoice (frontend/lib/services/print/invoice_pdf.dart), on A4 or A5
// (?p=a4|a5). Ported from Billing Software backend/src/invoiceHtml.js. Keep
// the two in step: same sections, same order, same "Rs." money. The Print
// button's code is public/invoice.js (the CSP allows no inline script).

const { STATES, splitRows } = require('./gst');
const { toPaise } = require('./money');

const ONES = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
  'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
  'Seventeen', 'Eighteen', 'Nineteen'];
const TENS = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

function threeDigits(n) {
  const parts = [];
  if (n >= 100) parts.push(`${ONES[Math.floor(n / 100)]} Hundred`);
  const rest = n % 100;
  if (rest > 0 && rest < 20) parts.push(ONES[rest]);
  else if (rest >= 20) parts.push(rest % 10 ? `${TENS[Math.floor(rest / 10)]} ${ONES[rest % 10]}` : TENS[rest / 10]);
  return parts.join(' ');
}

function indianWords(n) {
  if (n === 0) return 'Zero';
  const crore = Math.floor(n / 10000000);
  const lakh = Math.floor(n / 100000) % 100;
  const thousand = Math.floor(n / 1000) % 100;
  const rest = n % 1000;
  return [
    crore && `${indianWords(crore)} Crore`,
    lakh && `${threeDigits(lakh)} Lakh`,
    thousand && `${threeDigits(thousand)} Thousand`,
    rest && threeDigits(rest),
  ].filter(Boolean).join(' ');
}

// Same wording as amountToWords() in frontend/lib/core/amount_words.dart.
function amountToWords(amount) {
  const totalPaise = Math.round(Math.abs(Number(amount)) * 100);
  const rupees = Math.floor(totalPaise / 100);
  const paise = totalPaise % 100;
  return `${amount < 0 ? 'Minus ' : ''}${indianWords(rupees)} Rupees` +
    `${paise ? ` and ${indianWords(paise)} Paise` : ''} only`;
}

const esc = s => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const amt = v => Number(v).toFixed(2);
const money = v => `Rs.${amt(v)}`;
const rate = r => (r == null ? '' : String(Number(r)));
const dmy = d => {
  const s = d instanceof Date ? d.toISOString().slice(0, 10) : String(d).slice(0, 10);
  const [y, m, day] = s.split('-');
  return `${day}-${m}-${y}`;
};
const unitLabel = i => (i.available_unit == null ? '' : `${Number(i.available_unit)} ${i.measuring_unit || ''}`.trim());
// A price-0 line was given free: by a scheme or by hand (the app's InvoiceItem.freeLabel).
const isFree = i => toPaise(i.price) === 0;
const freeLabel = i => (i.scheme_name ? `Offer: ${i.scheme_name}` : 'Free');
function qtyLabel(i) {
  if (!i.qty_per_box) return String(i.quantity);
  if (!i.loose_qty) return `${i.quantity} box`;
  if (!i.quantity) return `${i.loose_qty} pcs`;
  return `${i.quantity} box + ${i.loose_qty} pcs`;
}

// Page widths in CSS px (96 dpi): the viewport is pinned to the page so a
// phone shows the whole sheet zoomed to fit, like the PDF viewer.
const PAGES = { a4: { css: '210mm', px: 794, size: 'A4' }, a5: { css: '148mm', px: 559, size: 'A5' } };

const CSS = `
  *{box-sizing:border-box;margin:0;padding:0}
  body{background:#eef0f4;font-family:Helvetica,Arial,sans-serif;color:#000}
  .page{background:#fff;margin:0 auto;padding:20pt 20pt 8pt;display:flex;flex-direction:column}
  h1{text-align:center;font-size:15pt;margin-bottom:6pt}
  .cancel{text-align:center;color:#c62828;font-weight:bold;margin-bottom:6pt}
  table{width:100%;border-collapse:collapse}
  .box td{border:0.8pt solid #000;vertical-align:top}
  .co{padding:8pt;font-size:9pt;line-height:1.35}
  .co .wrap{display:flex;gap:8pt}
  .co .logo{width:52pt;height:52pt;object-fit:contain;flex:none}
  .co .name{font-size:14pt;font-weight:bold}
  .kv{padding:6pt}.kv+.kv{border-top:0.8pt solid #000}
  .k{font-size:8pt}.v{font-size:10pt;font-weight:bold}
  .to{border:0.8pt solid #000;border-top:none;padding:8pt;font-size:9pt}
  .to .v{font-size:11pt}
  .grid{font-size:8.5pt;margin-top:6pt}
  .grid th,.grid td{border:0.5pt solid #000;padding:3pt;text-align:left}
  .grid thead th{background:#e0e0e0}
  .grid .r{text-align:right}.grid .b td{font-weight:bold}
  .sum{display:flex;gap:10pt;margin-top:8pt}
  .words{flex:3;font-size:9pt}
  .tot{flex:2;border:0.6pt solid #000;align-self:flex-start}
  .tr{display:flex;justify-content:space-between;padding:2.5pt 8pt;font-size:9.5pt}
  .tr.b{font-size:11pt;font-weight:bold;border-top:0.6pt solid #000}
  .foot{display:flex;justify-content:space-between;align-items:flex-end;gap:10pt;margin-top:14pt;font-size:8.5pt}
  .foot b{display:block;font-size:9pt}
  .sign{border:0.6pt solid #000;width:160pt;height:56pt;padding:4pt;display:flex;flex-direction:column;justify-content:space-between}
  .brand{margin-top:auto;padding-top:12pt;text-align:right;font-size:7pt;font-style:italic;color:#757575}
  .actions{text-align:center;padding:16px}
  .actions button{margin:4px;background:#1a1a2e;color:#fff;border:none;border-radius:6px;padding:12px 22px;font:600 14px Helvetica,Arial,sans-serif;cursor:pointer}
  #vt-open{display:none;margin:14px auto 0;max-width:420px;padding:14px;border:1px solid #ddd;border-radius:8px;background:#fffbe6;font:14px/1.45 Helvetica,Arial,sans-serif}
  @media print{body{background:#fff}.actions{display:none}}
`;

/**
 * inv: an invoices row with items and charges (parsed); co: the company row
 * with print_settings parsed (lib/printSettings.js); logo: a data: URI or null.
 */
function renderInvoice({ paper, inv, co, logo }) {
  const page = PAGES[paper] || PAGES.a4;
  const a5 = page === PAGES.a5;
  const ps = co.print_settings;
  const gst = !!inv.gst_applied;
  const title = gst ? 'Tax Invoice' : 'Invoice';
  const items = inv.items;
  const charges = inv.charges || [];
  const showMrp = ps.show_mrp && !a5 && items.some(i => i.mrp != null);
  const anyDisc = items.some(i => Number(i.discount_amount) > 0);

  // A4: Sr, Item, HSN, Qty, MRP, Rate, Disc, Taxable, GST %, Tax, Amount.
  // A5: Item, Qty, Rate, Disc, GST %, Amount.
  const cols = [
    !a5 && ['Sr', (i, n) => n + 1],
    ['Item', i => esc(`${i.product_name || ''}${unitLabel(i) ? ` ${unitLabel(i)}` : ''}`)
      + (isFree(i) ? `<br/><small>${esc(freeLabel(i))}</small>` : ''), 'item'],
    !a5 && gst && ['HSN', i => esc(i.hsn_code || '')],
    ['Qty', i => qtyLabel(i), 'r'],
    showMrp && ['MRP', i => (i.mrp == null ? '' : amt(i.mrp)), 'r'],
    ['Rate', i => (isFree(i) ? 'FREE' : amt(i.price)), 'r'],
    anyDisc && ['Disc', i => (Number(i.discount_amount) > 0 ? amt(i.discount_amount) : ''), 'r'],
    !a5 && gst && ['Taxable', i => amt(i.taxable_amount), 'r', 'taxable_amount'],
    gst && ['GST %', i => rate(i.tax_rate), 'r'],
    !a5 && gst && ['Tax', i => amt(i.tax_amount), 'r', 'tax_amount'],
    ['Amount', i => amt(i.total_price), 'r', 'total_price'],
  ].filter(Boolean);
  const cls = c => (c[2] === 'r' ? ' class="r"' : '');
  const sumOf = f => items.reduce((s, i) => s + Number(i[f]), 0);
  const head = cols.map(c => `<th${cls(c)}>${c[0]}</th>`).join('');
  const rows = items.map((i, n) => `<tr>${cols.map(c => `<td${cls(c)}>${c[1](i, n)}</td>`).join('')}</tr>`).join('');
  const foot = cols.map(c => `<td${cls(c)}>${c[2] === 'item' ? 'Total' : c[3] ? amt(sumOf(c[3])) : ''}</td>`).join('');

  // HSN-wise rows, per code and rate (charges with a rate as "Charges").
  const groups = new Map();
  const add = (code, r, taxable, tax) => {
    const k = `${code}|${r}`;
    const g = groups.get(k) || { code, tax_rate: r, taxable: 0, tax: 0 };
    g.taxable += toPaise(taxable);
    g.tax += toPaise(tax);
    groups.set(k, g);
  };
  for (const i of items) if (Number(i.tax_amount) || i.tax_rate != null) add(i.hsn_code || '', i.tax_rate, i.taxable_amount, i.tax_amount);
  for (const c of charges) if (c.tax_rate != null) add('Charges', c.tax_rate, c.amount, c.tax);
  const hsn = gst && ps.show_hsn_summary ? splitRows([...groups.values()], !!inv.is_interstate) : [];
  const p = v => amt(v / 100);
  const hsnTable = !hsn.length ? '' : inv.is_interstate
    ? `<table class="grid"><thead><tr><th>HSN/SAC</th><th class="r">Taxable</th><th class="r">IGST %</th><th class="r">IGST</th><th class="r">Total tax</th></tr></thead><tbody>
      ${hsn.map(g => `<tr><td>${esc(g.code)}</td><td class="r">${p(g.taxable)}</td><td class="r">${rate(g.tax_rate)}</td><td class="r">${p(g.igst)}</td><td class="r">${p(g.tax)}</td></tr>`).join('')}</tbody></table>`
    : `<table class="grid"><thead><tr><th>HSN/SAC</th><th class="r">Taxable</th><th class="r">CGST %</th><th class="r">CGST</th><th class="r">SGST %</th><th class="r">SGST</th><th class="r">Total tax</th></tr></thead><tbody>
      ${hsn.map(g => `<tr><td>${esc(g.code)}</td><td class="r">${p(g.taxable)}</td><td class="r">${rate(g.tax_rate / 2)}</td><td class="r">${p(g.cgst)}</td><td class="r">${rate(g.tax_rate / 2)}</td><td class="r">${p(g.sgst)}</td><td class="r">${p(g.tax)}</td></tr>`).join('')}</tbody></table>`;

  const ro = Number(inv.round_off || 0);
  const bank = ps.bank;
  const bankLines = ps.show_bank ? [
    bank.account_name && `A/c name: ${bank.account_name}`,
    bank.account_no && `A/c no: ${bank.account_no}`,
    bank.bank_name && `${bank.bank_name}${bank.branch ? `, ${bank.branch}` : ''}`,
    bank.ifsc && `IFSC: ${bank.ifsc}`,
  ].filter(Boolean) : [];
  const pos = gst && inv.place_of_supply ? `${STATES[inv.place_of_supply] || ''} (${inv.place_of_supply})` : null;
  const cancelled = inv.status === 'cancelled';

  return shell(paper, `${title} ${inv.invoice_no}`, `
  <h1>${title}</h1>
  ${cancelled ? `<div class="cancel">CANCELLED${inv.cancel_reason ? `: ${esc(inv.cancel_reason)}` : ''}</div>` : ''}
  ${letterhead(co, logo, [['Invoice No.', inv.invoice_no], ['Date', dmy(inv.invoice_date)], pos && ['Place of supply', pos]])}
  ${party('Bill To', [inv.buyer_name || inv.shop_name, inv.buyer_address,
    inv.buyer_mobile && `Contact No.: ${inv.buyer_mobile}`, inv.buyer_gstin && `GSTIN: ${inv.buyer_gstin}`])}
  <table class="grid"><thead><tr>${head}</tr></thead><tbody>${rows}<tr class="b">${foot}</tr></tbody></table>
  <div class="sum">
    <div class="words"><div class="k">Amount in words</div><div class="v">${amountToWords(inv.total)}</div></div>
    <div class="tot">
      ${inv.subtotal != null ? tr('Subtotal', money(inv.subtotal)) : ''}
      ${Number(inv.discount_amount) > 0 ? tr('Discount', `- ${money(inv.discount_amount)}`) : ''}
      ${gst ? tr('Taxable', money(inv.taxable_amount)) : ''}
      ${Number(inv.cgst) > 0 ? tr('CGST', money(inv.cgst)) : ''}
      ${Number(inv.sgst) > 0 ? tr('SGST', money(inv.sgst)) : ''}
      ${Number(inv.igst) > 0 ? tr('IGST', money(inv.igst)) : ''}
      ${charges.map(c => tr(esc(c.name), `+ ${money(c.amount)}`)).join('')}
      ${ro ? tr('Round off', `${ro < 0 ? '- ' : '+ '}${money(Math.abs(ro))}`) : ''}
      ${tr('Total', money(inv.total), true)}
    </div>
  </div>
  ${hsnTable}
  <div class="foot">
    <div>
      ${bankLines.length ? `<b>Bank details</b>${bankLines.map(esc).join('<br/>')}<br/><br/>` : ''}
      ${ps.show_terms && ps.terms_text.trim() ? `<b>Terms and conditions</b>${esc(ps.terms_text)}` : ''}
    </div>
    ${signature(co)}
  </div>`);
}

// ── Shared by every document page ────────────────────────────────────────────

const tr = (k, v, b) => `<div class="tr${b ? ' b' : ''}"><span>${k}</span><span>${v}</span></div>`;

// The company block beside the document's facts ([label, value] pairs; falsy skipped).
function letterhead(co, logo, facts) {
  return `<table class="box"><tr>
    <td class="co" style="width:60%"><div class="wrap">
      ${logo && co.print_settings.show_logo ? `<img src="${logo}" class="logo" alt=""/>` : ''}
      <div>
        <div class="name">${esc(co.company_name)}</div>
        ${co.address ? `<div>${esc(co.address)}</div>` : ''}
        ${co.phone ? `<div>Ph: ${esc(co.phone)}</div>` : ''}
        ${co.gst_enabled && co.gstin_no ? `<div>GSTIN: ${esc(co.gstin_no)}</div>` : ''}
        ${co.fssai_no ? `<div>FSSAI: ${esc(co.fssai_no)}</div>` : ''}
      </div>
    </div></td>
    <td style="padding:0">${facts.filter(Boolean).map(([k, v]) =>
    `<div class="kv"><div class="k">${k}</div><div class="v">${esc(v)}</div></div>`).join('')}</td>
  </tr></table>`;
}

// The buyer's block: the first line bold; empty lines skipped.
const party = (label, lines) => {
  const shown = lines.filter(l => l && String(l).trim());
  return `<div class="to"><div class="k">${label}</div>${shown.map((l, i) =>
    (i === 0 ? `<div class="v">${esc(l)}</div>` : `<div>${esc(l)}</div>`)).join('')}</div>`;
};

const signature = co => (co.print_settings.show_signature
  ? `<div class="sign"><b>For ${esc(co.company_name)}</b><span>Authorised signatory</span></div>` : '');

function shell(paper, title, body) {
  const page = PAGES[paper] || PAGES.a4;
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8"/>
<meta name="viewport" content="width=${page.px}"/>
<meta name="robots" content="noindex"/>
<title>${esc(title)}</title>
<style>${CSS}
  .page{width:${page.css};min-height:calc(${page.css} * 1.4142)}
  @page{size:${page.size};margin:0}
</style>
</head>
<body>
<div class="page">${body}
  <div class="brand">Powered by Vengurlatech</div>
</div>
<div class="actions">
  <button type="button" id="vt-print">Print / Save as PDF</button>
  <div id="vt-open">This browser can't print. Open this page in your browser (in WhatsApp: tap &#8942; at the top right, then <b>Open in browser</b>).</div>
</div>
<script src="/invoice.js"></script>
</body>
</html>`;
}

const MODE_LABEL = { cash: 'Cash', upi: 'UPI', card: 'Card', cheque: 'Cheque', bank: 'Bank transfer', other: 'Other' };

// GET /r/:token. rc: a receipts row with tenders and, when known, the
// settlement (previous_balance, balance_after, settled; ledger.settlement).
function renderReceipt({ paper, rc, co, logo }) {
  const cancelled = rc.status === 'cancelled';
  const rows = rc.tenders.map(t => `<tr><td>${MODE_LABEL[t.mode] || esc(t.mode)}</td>
    <td>${esc(t.reference || '')}${t.cheque_date ? ` (${dmy(t.cheque_date)})` : ''}</td><td class="r">${amt(t.amount)}</td></tr>`).join('');
  const has = rc.previous_balance != null;
  const modes = [...new Set(rc.tenders.map(t => MODE_LABEL[t.mode] || t.mode))].join(', ');
  const settled = rc.settled?.length ? `<table class="grid"><thead><tr><th colspan="5">Settled invoices</th></tr>
    <tr><th>Invoice</th><th>Date</th><th class="r">Bill</th><th class="r">Paid</th><th class="r">Due</th></tr></thead>
    <tbody>${rc.settled.map(s => `<tr><td>${esc(s.no)}</td><td>${s.date ? dmy(s.date) : ''}</td><td class="r">${amt(s.bill)}</td>
      <td class="r">${amt(s.paid)}</td><td class="r">${amt(s.due)}</td></tr>`).join('')}</tbody></table>` : '';
  return shell(paper, `Payment Receipt ${rc.receipt_no}`, `
  <h1>Payment Receipt</h1>
  ${cancelled ? `<div class="cancel">CANCELLED${rc.cancel_reason ? `: ${esc(rc.cancel_reason)}` : ''}</div>` : ''}
  ${letterhead(co, logo, [['Receipt No.', rc.receipt_no], ['Date', dmy(rc.receipt_date)], rc.emp_name && ['Collected by', rc.emp_name]])}
  ${party('Received from', [rc.shop_name])}
  <table class="grid"><thead><tr><th>Mode</th><th>Reference</th><th class="r">Amount</th></tr></thead>
    <tbody>${rows}<tr class="b"><td>Total</td><td></td><td class="r">${amt(rc.total)}</td></tr></tbody></table>
  <div class="sum">
    <div class="words"><div class="k">Amount in words</div><div class="v">${amountToWords(rc.total)}</div>
      ${rc.notes ? `<div class="k">Notes</div><div>${esc(rc.notes)}</div>` : ''}</div>
    <div class="tot">${has ? `
      ${tr('Previous balance', money(rc.previous_balance))}
      ${tr(`Paid${modes ? ` (${esc(modes)})` : ''}`, `- ${money(rc.total)}`)}
      ${tr('Balance after', money(rc.balance_after), true)}` : tr('Total received', money(rc.total), true)}</div>
  </div>
  ${settled}
  <div class="foot"><div></div>${signature(co)}</div>`);
}

const REASON_LABEL = { damaged: 'Damaged', expired: 'Expired', unsold: 'Unsold', rate_diff: 'Rate difference', other: 'Other' };

// GET /cn/:token. cn: a credit note with items (services/creditNotes.js).
function renderCreditNote({ paper, cn, co, logo }) {
  const gst = !!cn.gst_applied;
  const cancelled = cn.status === 'cancelled';
  const rows = cn.items.map(i => `<tr><td>${esc(`${i.product_name || ''}${unitLabel(i) ? ` ${unitLabel(i)}` : ''}`)}</td>
    <td class="r">${qtyLabel(i)}</td>${gst ? `<td class="r">${amt(i.taxable_amount)}</td><td class="r">${rate(i.tax_rate)}</td>
    <td class="r">${amt(i.tax_amount)}</td>` : ''}<td class="r">${amt(i.total_price)}</td></tr>`).join('');
  const settle = cn.settle_mode === 'refund' ? `Refunded (${MODE_LABEL[cn.refund_mode] || esc(cn.refund_mode)})` : 'Adjusted against the balance';
  return shell(paper, `Credit Note ${cn.cn_no}`, `
  <h1>Credit Note</h1>
  ${cancelled ? `<div class="cancel">CANCELLED${cn.cancel_reason ? `: ${esc(cn.cancel_reason)}` : ''}</div>` : ''}
  ${letterhead(co, logo, [['Credit Note No.', cn.cn_no], ['Date', dmy(cn.cn_date)],
    ['Against invoice', `${cn.invoice_no} (${dmy(cn.invoice_date)})`]])}
  ${party('Issued to', [cn.shop_name, cn.buyer_address, cn.buyer_gstin && `GSTIN: ${cn.buyer_gstin}`])}
  <table class="grid"><thead><tr><th>Item</th><th class="r">Qty</th>${gst
    ? '<th class="r">Taxable</th><th class="r">GST %</th><th class="r">Tax</th>' : ''}<th class="r">Amount</th></tr></thead>
    <tbody>${rows}</tbody></table>
  <div class="sum">
    <div class="words"><div class="k">Amount in words</div><div class="v">${amountToWords(cn.total)}</div>
      <div class="k">Reason</div><div>${REASON_LABEL[cn.reason] || esc(cn.reason)} &middot; ${settle}</div>
      ${cn.notes ? `<div class="k">Notes</div><div>${esc(cn.notes)}</div>` : ''}</div>
    <div class="tot">
      ${gst ? tr('Taxable', money(cn.taxable_amount)) : ''}
      ${Number(cn.cgst) > 0 ? tr('CGST', money(cn.cgst)) : ''}
      ${Number(cn.sgst) > 0 ? tr('SGST', money(cn.sgst)) : ''}
      ${Number(cn.igst) > 0 ? tr('IGST', money(cn.igst)) : ''}
      ${tr('Total', money(cn.total), true)}
    </div>
  </div>
  <div class="foot"><div></div>${signature(co)}</div>`);
}

const Q_STATUS = { converted: 'ORDERED', cancelled: 'CANCELLED' };

// GET /q/:token. q: a quotation with its priced lines (services/quotations.js).
// Tax is shown as one GST column: CGST/SGST or IGST is decided on the invoice.
function renderQuotation({ paper, q, co, logo }) {
  const gst = q.lines.some(l => l.tax_rate != null);
  const rows = q.lines.map(i => `<tr><td>${esc(`${i.product_name || ''}${unitLabel(i) ? ` ${unitLabel(i)}` : ''}`)}</td>
    <td class="r">${qtyLabel(i)}</td><td class="r">${amt(i.price)}</td>${gst ? `<td class="r">${amt(i.taxable_amount)}</td>
    <td class="r">${rate(i.tax_rate)}</td><td class="r">${amt(i.tax_amount)}</td>` : ''}<td class="r">${amt(i.total_price)}</td></tr>`).join('');
  return shell(paper, `Quotation ${q.quotation_no}`, `
  <h1>Quotation</h1>
  ${Q_STATUS[q.status] ? `<div class="cancel">${Q_STATUS[q.status]}</div>` : ''}
  ${letterhead(co, logo, [['Quotation No.', q.quotation_no], ['Date', dmy(q.quotation_date)],
    q.valid_until && ['Valid until', dmy(q.valid_until)]])}
  ${party('Prepared for', [q.shop_name, q.address])}
  <table class="grid"><thead><tr><th>Item</th><th class="r">Qty</th><th class="r">Rate</th>${gst
    ? '<th class="r">Taxable</th><th class="r">GST %</th><th class="r">Tax</th>' : ''}<th class="r">Amount</th></tr></thead>
    <tbody>${rows}</tbody></table>
  <div class="sum">
    <div class="words"><div class="k">Amount in words</div><div class="v">${amountToWords(q.total)}</div>
      ${q.notes ? `<div class="k">Notes</div><div>${esc(q.notes)}</div>` : ''}</div>
    <div class="tot">
      ${tr('Subtotal', money(q.subtotal))}
      ${Number(q.discount_amount) > 0 ? tr('Discount', `-${money(q.discount_amount)}`) : ''}
      ${gst ? tr('GST', money(q.tax_amount)) : ''}
      ${tr('Total', money(q.total), true)}
    </div>
  </div>
  <div class="foot"><div>${q.valid_until ? `Prices hold until ${dmy(q.valid_until)}.` : ""}</div>${signature(co)}</div>`);
}

module.exports = { renderInvoice, renderReceipt, renderCreditNote, renderQuotation, amountToWords, PAGES };
