const { test } = require('node:test');
const assert = require('node:assert/strict');
const { renderInvoice, renderReceipt, renderQuotation, amountToWords } = require('../../src/lib/invoiceHtml');
const { splitTax, splitRows } = require('../../src/lib/gst');
const printSettings = require('../../src/lib/printSettings');

test('amount in words: Indian system, paise, as the app prints it', () => {
  assert.equal(amountToWords(24072), 'Twenty Four Thousand Seventy Two Rupees only');
  assert.equal(amountToWords(100000), 'One Lakh Rupees only');
  assert.equal(amountToWords(1234.5), 'One Thousand Two Hundred Thirty Four Rupees and Fifty Paise only');
  assert.equal(amountToWords(12345678), 'One Crore Twenty Three Lakh Forty Five Thousand Six Hundred Seventy Eight Rupees only');
  assert.equal(amountToWords(0), 'Zero Rupees only');
});

test('gst: HSN rows split so they add up to the invoice split', () => {
  const rows = [
    { code: '1001', tax_rate: 5, tax: 101 }, { code: '1002', tax_rate: 5, tax: 101 },
    { code: '2001', tax_rate: 18, tax: 1801 }, { code: '1003', tax_rate: 5, tax: 7 },
  ];
  const split = splitRows(rows, false);
  const total = splitTax(rows, false);
  assert.equal(split.reduce((s, r) => s + r.cgst, 0), total.cgst);
  assert.equal(split.reduce((s, r) => s + r.sgst, 0), total.sgst);
  for (const r of split) assert.ok(Math.abs(r.cgst - r.sgst) <= 1 && r.cgst + r.sgst === r.tax);
  assert.deepEqual(splitRows(rows, true).map(r => r.igst), [101, 101, 1801, 7]);
});

const line = (over = {}) => ({
  product_name: 'Biscuit <b>', measuring_unit: 'g', available_unit: 200, mrp: 30, quantity: 2, loose_qty: 3,
  qty_per_box: 12, price: 240, discount_amount: 10, tax_rate: 18, hsn_code: '1905',
  taxable_amount: 500, tax_amount: 90, total_price: 590, ...over,
});
const invoice = (over = {}) => ({
  invoice_no: 'INV/26/0001', invoice_date: new Date('2026-12-24'), status: 'active', gst_applied: true,
  is_interstate: false, place_of_supply: '27', buyer_name: 'Shop & Co', buyer_gstin: '27AAPFU0939F1ZV',
  subtotal: 510, discount_amount: 10, taxable_amount: 500, cgst: 45, sgst: 45, igst: 0, round_off: 0, total: 590,
  charges: [], items: [line()], ...over,
});
const co = { company_name: 'Acme', gst_enabled: true, gstin_no: '27AAPFU0939F1ZV', print_settings: printSettings.parse(null) };

test('invoice page: A4 and A5, GST and not, escaped', () => {
  const a4 = renderInvoice({ paper: 'a4', inv: invoice(), co, logo: null });
  assert.match(a4, /Tax Invoice/);
  assert.match(a4, /size:A4/);
  assert.match(a4, /<th>HSN<\/th>/);
  assert.match(a4, /2 box \+ 3 pcs/);
  assert.match(a4, /Maharashtra \(27\)/);
  assert.match(a4, /Five Hundred Ninety Rupees only/);
  assert.match(a4, /Biscuit &lt;b&gt;/);
  assert.match(a4, /Shop &amp; Co/);
  assert.doesNotMatch(a4, /<script>/, 'no inline script (CSP)');
  assert.match(a4, /<script src="\/invoice.js"><\/script>/);

  const a5 = renderInvoice({ paper: 'a5', inv: invoice(), co, logo: null });
  assert.match(a5, /size:A5/);
  assert.doesNotMatch(a5, /<th>HSN<\/th>/, 'A5 moves HSN to the summary');
  assert.match(a5, /HSN\/SAC/);

  const plain = renderInvoice({
    paper: 'a4', co,
    inv: invoice({ gst_applied: false, cgst: 0, sgst: 0, total: 500, items: [line({ tax_rate: null, tax_amount: 0, hsn_code: null })] }),
  });
  assert.match(plain, /<h1>Invoice<\/h1>/);
  assert.doesNotMatch(plain, /HSN|CGST/);

  const igst = renderInvoice({ paper: 'a4', co, inv: invoice({ is_interstate: true, cgst: 0, sgst: 0, igst: 90 }) });
  assert.match(igst, /IGST %/);
  assert.doesNotMatch(igst, /CGST/);

  assert.match(renderInvoice({ paper: 'a4', co, inv: invoice({ status: 'cancelled', cancel_reason: 'wrong shop' }) }), /CANCELLED: wrong shop/);
});

test('invoice page: free lines show FREE and their offer (a scheme) or Free (by hand)', () => {
  const free = { price: 0, discount_amount: 0, taxable_amount: 0, tax_amount: 0, total_price: 0 };
  const html = renderInvoice({ paper: 'a5', co, logo: null, inv: invoice({ items: [line(),
    line({ ...free, product_name: 'Tea', scheme_name: 'Buy 10 <get> 1' }), line({ ...free, product_name: 'Rusk' })] }) });
  assert.equal(html.match(/>FREE</g).length, 2);
  assert.match(html, /Tea 200 g<br\/><small>Offer: Buy 10 &lt;get&gt; 1<\/small>/);
  assert.match(html, /Rusk 200 g<br\/><small>Free<\/small>/);
  assert.match(html, />240\.00</, 'a paid line keeps its rate');
});

test('receipt page: previous balance, paid by mode, balance after, settled invoices; none without a settlement', () => {
  const rc = {
    receipt_no: 'RCPT/26/0001', receipt_date: '2026-12-24', status: 'active', shop_name: 'Shop A', total: 1500, notes: null,
    tenders: [{ mode: 'cash', amount: 1000 }, { mode: 'card', amount: 500 }],
  };
  const plain = renderReceipt({ paper: 'a4', co, logo: null, rc });
  assert.match(plain, /Total received/);
  assert.match(plain, /<td>Card<\/td>/);
  assert.doesNotMatch(plain, /Previous balance|Settled invoices/);

  const html = renderReceipt({ paper: 'a4', co, logo: null, rc: { ...rc, previous_balance: 2500, balance_after: 1000,
    settled: [{ no: 'INV/26/0001', date: '2026-12-01', bill: 1000, paid: 500, due: 0 },
      { no: 'Opening balance', date: null, bill: 2000, paid: 1000, due: 1000 }] } });
  assert.match(html, /Previous balance<\/span><span>Rs\.2500\.00/);
  assert.match(html, /Paid \(Cash, Card\)<\/span><span>- Rs\.1500\.00/);
  assert.match(html, /Balance after<\/span><span>Rs\.1000\.00/);
  assert.match(html, /Settled invoices/);
  assert.match(html, /<td>INV\/26\/0001<\/td><td>01-12-2026<\/td><td class="r">1000\.00<\/td>/);
  assert.match(html, /<td>Opening balance<\/td><td><\/td>/);
});

test('quotation page: lines, validity, GST column only when taxed, escaped, status stamp', () => {
  const q = {
    quotation_no: 'QT/26/0001', quotation_date: '2026-12-24', valid_until: '2027-01-08', status: 'open',
    shop_name: 'Shop <A>', address: 'Market Road', subtotal: 300, discount_amount: 0, tax_amount: 0, total: 300, notes: null,
    lines: [{ product_name: 'Tea', available_unit: 250, measuring_unit: 'g', quantity: 3, loose_qty: 0, qty_per_box: 12,
      price: 100, tax_rate: null, taxable_amount: 300, tax_amount: 0, total_price: 300 }],
  };
  const html = renderQuotation({ paper: 'a4', q, co: { ...co, gst_enabled: false }, logo: null });
  assert.match(html, /<h1>Quotation<\/h1>/);
  assert.match(html, /QT\/26\/0001/);
  assert.match(html, /Tea 250 g/);
  assert.match(html, /3 box/);
  assert.match(html, /Prices hold until 08-01-2027/);
  assert.match(html, /Shop &lt;A&gt;/);
  assert.doesNotMatch(html, /GST %/);
  assert.doesNotMatch(html, /class="cancel"/);

  const taxed = { ...q, status: 'converted', valid_until: null, lines: [{ ...q.lines[0], tax_rate: 5 }], tax_amount: 15, total: 315 };
  const html2 = renderQuotation({ paper: 'a5', q: taxed, co, logo: null });
  assert.match(html2, /GST %/);
  assert.match(html2, /ORDERED/);
  assert.doesNotMatch(html2, /Prices hold/);
});
