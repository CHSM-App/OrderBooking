// GST returns for one month (FEATURE_PLAN.md Phase 6): GSTR-1 (b2b, b2cl,
// b2cs, cdnr, hsn, docs), a GSTR-3B working, cross-checks, the GSTR-1 portal
// JSON and the GSTR-2B reconcile. Pure: services/gst.js reads the rows.
// Ported from Billing Software backend/src/gstReports.js. Differences:
// - Invoice and credit-note lines store their own taxable value and tax
//   (src/lib/money.js), so no discount ratio is applied here.
// - Shops have a state: a B2C sale's place of supply is the shop's, so an
//   interstate B2C invoice over Rs.1 lakh is B2CL (invoice-wise) and the rest
//   B2CS; GSTR-3B 3.2 lists the interstate B2C supplies.
// - Taxed charges (freight...) count with the lines, without an HSN.
const { STATES, gstinValid } = require('./gst');
const { toPaise } = require('./money');

const r2 = n => Math.round((Number(n) || 0) * 100) / 100;
// Halves of a tax figure, the odd paisa to CGST (as lib/gst.js splitTax).
const halves = tax => {
  const p = toPaise(tax);
  return [Math.ceil(p / 2) / 100, Math.floor(p / 2) / 100];
};
const heads = (tax, inter) => {
  if (inter) return { igst: r2(tax), cgst: 0, sgst: 0 };
  const [cgst, sgst] = halves(tax);
  return { igst: 0, cgst, sgst };
};
const posLabel = code => (STATES[code] ? `${code}-${STATES[code]}` : code || '');
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const iso = d => (d instanceof Date ? d.toISOString() : String(d || '')).slice(0, 10);
const dmy = d => { const [y, m, dd] = iso(d).split('-'); return `${dd}-${MON[m - 1]}-${y.slice(2)}`; };
const dmyJson = d => iso(d).split('-').reverse().join('-');

// App units -> GST UQC (anything else OTH-OTHERS; services NA).
const UQC = {
  pcs: 'NOS-NUMBERS', piece: 'NOS-NUMBERS', kg: 'KGS-KILOGRAMS', g: 'GMS-GRAMMES', gm: 'GMS-GRAMMES',
  l: 'LTR-LITRES', litre: 'LTR-LITRES', ltr: 'LTR-LITRES', ml: 'MLT-MILILITRE', m: 'MTR-METERS',
  dozen: 'DOZ-DOZENS', packet: 'PAC-PACKS', box: 'BOX-BOX', bottle: 'BTL-BOTTLES',
};
const uqcFor = (unit, hsn) => (String(hsn).startsWith('99') ? 'NA' : UQC[String(unit || 'pcs').toLowerCase()] || 'OTH-OTHERS');

const B2CL_LIMIT = 100000; // an interstate B2C invoice above this is reported invoice-wise

/**
 * How a document is filed. B2B needs a valid GSTIN (a "B2B" one without is
 * filed as B2C and listed as an issue). Place of supply: the buyer GSTIN's
 * state, else the shop's, else our own.
 */
function classify(doc, ownCode) {
  const g = String(doc.buyer_gstin || '').trim().toUpperCase();
  const wantsB2b = doc.supply_type === 'B2B' || (doc.supply_type == null && g !== '');
  const b2b = wantsB2b && gstinValid(g);
  const pos = b2b ? g.slice(0, 2) : doc.place_of_supply || ownCode;
  const inter = pos !== ownCode;
  const b2cl = !b2b && inter && Number(doc.total) > B2CL_LIMIT;
  return { b2b, b2cl, gstin: b2b ? g : null, pos, inter, badGstin: wantsB2b && !b2b };
}

function byRate(lines) {
  const m = new Map();
  for (const l of lines) {
    const g = m.get(l.rate) || { rate: l.rate, taxable: 0, tax: 0 };
    g.taxable += l.taxable;
    g.tax += l.tax;
    m.set(l.rate, g);
  }
  return [...m.values()].sort((a, b) => a.rate - b.rate);
}

const sumBy = (rows, k) => r2(rows.reduce((s, r) => s + (Number(r[k]) || 0), 0));
const taxed = l => l.rate > 0 && l.taxable !== 0;
const nil = l => l.rate === 0 && l.taxable !== 0;

// HSN summary (Table 12): lines [{ hsn, unit, name, quantity, rate, taxable, tax, inter, sign }].
function buildHsn(lines) {
  const m = new Map();
  for (const l of lines) {
    if (l.rate == null || l.taxable === 0) continue;
    const uqc = uqcFor(l.unit, l.hsn);
    const key = `${l.hsn}|${uqc}|${l.rate}`;
    const g = m.get(key) || { hsn: l.hsn, uqc, rate: l.rate, qty: 0, taxable: 0, igstTax: 0, intraTax: 0, names: new Map() };
    g.qty += l.sign * Number(l.quantity || 0);
    g.taxable += l.sign * l.taxable;
    if (l.inter) g.igstTax += l.sign * l.tax; else g.intraTax += l.sign * l.tax;
    if (l.name) g.names.set(l.name, (g.names.get(l.name) || 0) + 1);
    m.set(key, g);
  }
  return [...m.values()]
    .sort((a, b) => (a.hsn === b.hsn ? a.rate - b.rate : a.hsn < b.hsn ? -1 : 1))
    .map(g => {
      const [cgst, sgst] = halves(g.intraTax);
      return {
        hsn: g.hsn, description: [...g.names.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] || '', uqc: g.uqc,
        quantity: Math.round(g.qty * 1000) / 1000, total_value: r2(g.taxable + g.igstTax + g.intraTax),
        rate: g.rate, taxable_value: r2(g.taxable), igst: r2(g.igstTax), cgst, sgst, cess: 0,
      };
    });
}

/**
 * Documents issued (Table 13). A series is the number before its trailing
 * digits ('INV/26/', each phone's 'V12/26/'). Total counts cancelled ones;
 * gaps inside a series are returned for the issues list.
 */
function buildDocs(nature, docs) {
  const series = new Map();
  for (const d of docs) {
    const m = /^(.*?)(\d+)$/.exec(String(d.number || ''));
    if (!m) continue;
    const s = series.get(m[1]) || [];
    s.push({ n: Number(m[2]), number: d.number, cancelled: !!d.cancelled });
    series.set(m[1], s);
  }
  const rows = [];
  const gaps = [];
  for (const [prefix, list] of series) {
    list.sort((a, b) => a.n - b.n);
    const seen = new Set(list.map(d => d.n));
    const missing = [];
    for (let n = list[0].n + 1; n < list[list.length - 1].n; n++) if (!seen.has(n)) missing.push(n);
    if (missing.length) gaps.push({ prefix, missing });
    const cancelled = list.filter(d => d.cancelled).length;
    rows.push({ nature, from: list[0].number, to: list[list.length - 1].number, total: list.length, cancelled, net_issued: list.length - cancelled });
  }
  return { rows, gaps };
}

const section = (key, title, rows, note) => ({
  key, title, note: note || null, rows,
  totals: ['taxable_value', 'igst', 'cgst', 'sgst', 'cess'].reduce((t, k) => ({ ...t, [k]: sumBy(rows, k) }), {}),
});
const notTracked = (key, title) => section(key, title, [], 'Not tracked in RetailPulse');

// Lines of a document as the pack needs them (charges with a rate count too).
function linesOf(doc) {
  const lines = doc.lines.map(l => ({
    name: l.product_name, hsn: String(l.hsn_code || '').trim(), unit: l.measuring_unit,
    quantity: l.pieces ?? l.quantity, rate: l.tax_rate == null ? null : Number(l.tax_rate),
    taxable: Number(l.taxable_amount), tax: Number(l.tax_amount),
  }));
  for (const c of doc.charges || []) {
    lines.push({ name: c.name, hsn: '', unit: null, quantity: 0, rate: c.tax_rate == null ? null : Number(c.tax_rate), taxable: Number(c.amount), tax: Number(c.tax || 0), charge: true });
  }
  return lines;
}

/**
 * input: {
 *   business: { name, gstin }, month: 'YYYY-MM',
 *   invoices:  active invoices of the month [{ invoice_no, invoice_date, buyer_name, buyer_address,
 *              buyer_gstin, supply_type, place_of_supply, total, charges, lines: [{ product_name,
 *              hsn_code, measuring_unit, pieces, tax_rate, taxable_amount, tax_amount }] }],
 *   cancelled: [{ invoice_no }] (cancelled invoices of the month),
 *   creditNotes: active credit notes [{ cn_no, cn_date, total, buyer_*, supply_type,
 *              place_of_supply (the invoice's), lines: [...] }],
 *   purchases: [{ bill_no, bill_date, supplier_name, supplier_gstin, supplier_state, taxable_amount,
 *              cgst, sgst, igst, itc_eligible, lines: [{ tax_rate, taxable_amount }] }],
 * }
 */
function buildPack(input) {
  const ownGstin = String(input.business.gstin || '').toUpperCase();
  const ownCode = ownGstin.slice(0, 2);
  const issues = [];
  const issue = (type, ref, message) => issues.push({ type, ref, message });

  const b2b = [];
  const b2cl = [];
  const b2cGroups = new Map();
  const hsnB2bLines = [];
  const hsnB2cLines = [];
  const out31a = [];
  const out31c = [];
  const s32 = new Map(); // interstate B2C by place of supply (GSTR-3B 3.2)
  let nilB2bIntra = 0, nilB2bInter = 0, nilB2cIntra = 0, nilB2cInter = 0;
  const hsnLengths = new Set();

  const addB2c = (pos, inter, rate, taxable, tax) => {
    const key = `${pos}|${rate}`;
    const g = b2cGroups.get(key) || { pos, inter, rate, taxable: 0, tax: 0 };
    g.taxable += taxable;
    g.tax += tax;
    b2cGroups.set(key, g);
  };
  const add32 = (pos, taxable, tax) => {
    const g = s32.get(pos) || { pos, taxable: 0, igst: 0 };
    g.taxable += taxable;
    g.igst += tax;
    s32.set(pos, g);
  };
  const lineChecks = (ref, lines) => {
    for (const l of lines) {
      if (l.taxable === 0) continue;
      if (l.rate == null) issue('missing_rate', ref, `No GST rate: ${l.name || ''}`);
      if (l.charge) continue;
      if (!l.hsn) issue('missing_hsn', ref, `No HSN: ${l.name || ''}`);
      else {
        hsnLengths.add(l.hsn.length);
        if (l.hsn.length < 4) issue('short_hsn', ref, `HSN ${l.hsn} has fewer than 4 digits (${l.name || ''})`);
      }
    }
  };

  for (const inv of input.invoices) {
    const c = classify(inv, ownCode);
    const ref = inv.invoice_no;
    if (c.badGstin) issue('bad_gstin', ref, `Marked B2B but GSTIN "${inv.buyer_gstin || ''}" is missing or invalid: reported as B2C`);
    const lines = linesOf(inv);
    lineChecks(ref, lines);
    const rated = lines.filter(taxed);
    for (const g of byRate(rated)) {
      const common = { rate: g.rate, taxable_value: r2(g.taxable), cess: 0, ...heads(g.tax, c.inter), _pos: c.pos, _idt: dmyJson(inv.invoice_date) };
      if (c.b2b) {
        b2b.push({
          gstin: c.gstin, receiver_name: inv.buyer_name || '', invoice_number: inv.invoice_no,
          invoice_date: dmy(inv.invoice_date), invoice_value: r2(inv.total), pos: posLabel(c.pos),
          reverse_charge: 'N', applicable_pct: '', invoice_type: 'Regular B2B', ecom_gstin: '', ...common,
        });
      } else if (c.b2cl) {
        b2cl.push({
          invoice_number: inv.invoice_no, invoice_date: dmy(inv.invoice_date), invoice_value: r2(inv.total),
          pos: posLabel(c.pos), applicable_pct: '', ecom_gstin: '', ...common,
        });
      } else addB2c(c.pos, c.inter, g.rate, g.taxable, g.tax);
      if (!c.b2b && c.inter) add32(c.pos, g.taxable, g.tax);
    }
    const tTaxable = rated.reduce((s, l) => s + l.taxable, 0);
    const tTax = rated.reduce((s, l) => s + l.tax, 0);
    const voucher = { date: dmy(inv.invoice_date), number: inv.invoice_no, party: inv.buyer_name || '', short_add: String(inv.buyer_address || '').slice(0, 40) };
    if (rated.length) out31a.push({ ...voucher, taxable_value: r2(tTaxable), ...heads(tTax, c.inter), cess: 0 });
    const nilTaxable = lines.filter(nil).reduce((s, l) => s + l.taxable, 0);
    if (nilTaxable) {
      out31c.push({ ...voucher, taxable_value: r2(nilTaxable), igst: 0, cgst: 0, sgst: 0, cess: 0 });
      if (c.b2b) { if (c.inter) nilB2bInter += nilTaxable; else nilB2bIntra += nilTaxable; } else if (c.inter) nilB2cInter += nilTaxable; else nilB2cIntra += nilTaxable;
    }
    for (const l of lines) if (!l.charge) (c.b2b ? hsnB2bLines : hsnB2cLines).push({ ...l, inter: c.inter, sign: 1 });
  }
  if (hsnLengths.size > 1) issue('hsn_length_mixed', null, `HSN codes have mixed lengths (${[...hsnLengths].sort().join(', ')} digits): use one length`);

  // Credit notes: B2B ones to cdnr; B2C ones come off b2cs (and 3.2).
  const cdnr = [];
  for (const cn of input.creditNotes) {
    const c = classify(cn, ownCode);
    const lines = linesOf(cn);
    const rated = lines.filter(taxed);
    for (const g of byRate(rated)) {
      if (c.b2b) {
        cdnr.push({
          gstin: c.gstin, receiver_name: cn.buyer_name || '', note_number: cn.cn_no, note_date: dmy(cn.cn_date),
          note_type: 'C', pos: posLabel(c.pos), reverse_charge: 'N', note_supply_type: 'Regular B2B',
          note_value: r2(cn.total), applicable_pct: '', rate: g.rate, taxable_value: r2(g.taxable), cess: 0,
          ...heads(g.tax, c.inter), _pos: c.pos, _ndt: dmyJson(cn.cn_date),
        });
      } else addB2c(c.pos, c.inter, g.rate, -g.taxable, -g.tax);
      if (!c.b2b && c.inter) add32(c.pos, -g.taxable, -g.tax);
    }
    const tTaxable = rated.reduce((s, l) => s + l.taxable, 0);
    const tTax = rated.reduce((s, l) => s + l.tax, 0);
    if (rated.length) {
      const h = heads(tTax, c.inter);
      out31a.push({
        date: dmy(cn.cn_date), number: cn.cn_no, party: cn.buyer_name || '', short_add: String(cn.buyer_address || '').slice(0, 40),
        taxable_value: -r2(tTaxable), igst: -h.igst, cgst: -h.cgst, sgst: -h.sgst, cess: 0,
      });
    }
    for (const l of lines) if (!l.charge) (c.b2b ? hsnB2bLines : hsnB2cLines).push({ ...l, inter: c.inter, sign: -1 });
  }

  const b2cs = [...b2cGroups.values()]
    .filter(g => r2(g.taxable) !== 0)
    .sort((a, b) => (a.pos === b.pos ? a.rate - b.rate : a.pos < b.pos ? -1 : 1))
    .map(g => ({
      type: 'OE', pos: posLabel(g.pos), applicable_pct: '', rate: g.rate, taxable_value: r2(g.taxable), cess: 0,
      ecom_gstin: '', ...heads(g.tax, g.inter), _pos: g.pos, _inter: g.inter,
    }));
  const exemp = [
    { description: 'Inter-State supplies to registered persons', nil: r2(nilB2bInter), exempted: 0, non_gst: 0 },
    { description: 'Intra-State supplies to registered persons', nil: r2(nilB2bIntra), exempted: 0, non_gst: 0 },
    { description: 'Inter-State supplies to unregistered persons', nil: r2(nilB2cInter), exempted: 0, non_gst: 0 },
    { description: 'Intra-State supplies to unregistered persons', nil: r2(nilB2cIntra), exempted: 0, non_gst: 0 },
  ];
  const hsnB2b = buildHsn(hsnB2bLines);
  const hsnB2c = buildHsn(hsnB2cLines);

  const inv = buildDocs('Invoices for outward supply', [
    ...input.invoices.map(i => ({ number: i.invoice_no })),
    ...input.cancelled.map(i => ({ number: i.invoice_no, cancelled: true })),
  ]);
  const cnDocs = buildDocs('Credit Note', input.creditNotes.map(c => ({ number: c.cn_no })));
  for (const g of [...inv.gaps, ...cnDocs.gaps]) {
    const shown = g.missing.slice(0, 10).map(n => `${g.prefix}${n}`).join(', ');
    issue('number_gap', g.prefix, `Numbers missing in series ${g.prefix}: ${shown}${g.missing.length > 10 ? ` (+${g.missing.length - 10} more)` : ''}`);
  }

  // Purchases: GSTR-3B 4(A)(5) all other ITC, 4(D)(2) ineligible, 5 exempt inward.
  const itcOther = [], itcIneligible = [], exInter = [], exIntra = [];
  for (const p of input.purchases) {
    let taxable = 0, exempt = 0;
    for (const l of p.lines || []) {
      if (Number(l.tax_rate) > 0) taxable += Number(l.taxable_amount); else exempt += Number(l.taxable_amount);
    }
    const gstin = String(p.supplier_gstin || '').toUpperCase();
    const row = {
      date: dmy(p.bill_date), number: p.bill_no, party: p.supplier_name || '', short_add: gstin,
      taxable_value: r2(taxable), igst: r2(p.igst), cgst: r2(p.cgst), sgst: r2(p.sgst), cess: 0,
    };
    if (gstin && ownCode && gstin.slice(0, 2) !== ownCode && (row.cgst || row.sgst)) {
      issue('itc_head', p.bill_no, `${p.supplier_name} is in another state but the bill has CGST/SGST: ITC should be IGST`);
    }
    if (row.igst || row.cgst || row.sgst) {
      if (!gstin) issue('itc_no_gstin', p.bill_no, `${p.supplier_name}: GST on a bill without the supplier's GSTIN can't be claimed`);
      else (p.itc_eligible ? itcOther : itcIneligible).push(row);
    }
    if (exempt) (p.supplier_state && p.supplier_state !== ownCode ? exInter : exIntra).push({ ...row, taxable_value: r2(exempt), igst: 0, cgst: 0, sgst: 0 });
  }

  const s31a = section('3.1(a)', 'Outward taxable supplies (other than zero rated, nil rated and exempted)', out31a);
  const s4a5 = section('4(A)(5)', 'All other ITC', itcOther);
  const netItc = ['igst', 'cgst', 'sgst', 'cess'].reduce((t, k) => ({ ...t, [k]: s4a5.totals[k] }), {});
  const gstr3b = {
    title: 'GSTR-3B working',
    sections: [
      s31a,
      notTracked('3.1(b)', 'Outward taxable supplies (zero rated)'),
      section('3.1(c)', 'Other outward supplies (nil rated, exempted)', out31c),
      notTracked('3.1(d)', 'Inward supplies (liable to reverse charge)'),
      notTracked('3.1(e)', 'Non-GST outward supplies'),
      section('3.2', 'Inter-state supplies to unregistered persons',
        [...s32.values()].map(g => ({ pos: posLabel(g.pos), taxable_value: r2(g.taxable), igst: r2(g.igst), cgst: 0, sgst: 0, cess: 0 }))),
      s4a5,
      section('4(D)(2)', 'Ineligible ITC', itcIneligible),
      section('5-inter', 'Exempt, nil-rated and non-GST inward supplies: inter-state', exInter),
      section('5-intra', 'Exempt, nil-rated and non-GST inward supplies: intra-state', exIntra),
    ],
    net_itc: netItc,
    summary: ['igst', 'cgst', 'sgst', 'cess'].map(k => ({
      head: k.toUpperCase(), payable: s31a.totals[k], net_itc: netItc[k], net_liability: r2(s31a.totals[k] - netItc[k]),
    })),
  };

  // Cross-checks.
  const taxOf = rows => r2(sumBy(rows, 'igst') + sumBy(rows, 'cgst') + sumBy(rows, 'sgst'));
  const check = (name, left, right) => {
    const difference = r2(left - right);
    return { check: name, left: r2(left), right: r2(right), difference, result: Math.abs(difference) < 1 ? 'PASS' : 'FAIL' };
  };
  const b2bNet = sumBy(b2b, 'taxable_value') - sumBy(cdnr, 'taxable_value');
  // Taxed charges are in the rate tables but not the HSN tables.
  const chargeTax = input.invoices.reduce((s, d) => s + (d.charges || [])
    .reduce((a, ch) => a + (Number(ch.tax_rate) > 0 ? Number(ch.tax || 0) : 0), 0), 0);
  const reconciliation = [
    check('b2b - cdnr + b2cl + b2cs taxable = GSTR-3B 3.1(a)', b2bNet + sumBy(b2cl, 'taxable_value') + sumBy(b2cs, 'taxable_value'), s31a.totals.taxable_value),
    check('HSN tax = b2b - cdnr + b2cl + b2cs tax, less charges',
      taxOf(hsnB2b) + taxOf(hsnB2c), taxOf(b2b) - taxOf(cdnr) + taxOf(b2cl) + taxOf(b2cs) - chargeTax),
    check('documents issued (net of cancelled) = invoices', inv.rows.reduce((s, r) => s + r.net_issued, 0), input.invoices.length),
    check('Data issues found', issues.length, 0),
  ];

  // GSTR-1 portal JSON.
  const [y, m] = input.month.split('-');
  const itm = (r, i) => ({ num: i + 1, itm_det: { txval: r.taxable_value, rt: r.rate, iamt: r.igst, camt: r.cgst, samt: r.sgst, csamt: 0 } });
  const group = (rows, key) => rows.reduce((acc, r) => acc.set(r[key], [...(acc.get(r[key]) || []), r]), new Map());
  const hsnJson = rows => rows.map((r, i) => ({
    num: i + 1, hsn_sc: r.hsn, desc: r.description, uqc: r.uqc.split('-')[0], qty: r.quantity,
    rt: r.rate, txval: r.taxable_value, iamt: r.igst, camt: r.cgst, samt: r.sgst, csamt: 0,
  }));
  const portalJson = {
    gstin: ownGstin,
    fp: `${m}${y}`,
    b2b: [...group(b2b, 'gstin')].map(([ctin, rows]) => ({
      ctin,
      inv: [...group(rows, 'invoice_number')].map(([inum, irows]) => ({
        inum, idt: irows[0]._idt, val: irows[0].invoice_value, pos: irows[0]._pos, rchrg: 'N', inv_typ: 'R', itms: irows.map(itm),
      })),
    })),
    b2cl: [...group(b2cl, '_pos')].map(([pos, rows]) => ({
      pos,
      inv: [...group(rows, 'invoice_number')].map(([inum, irows]) => ({
        inum, idt: irows[0]._idt, val: irows[0].invoice_value,
        itms: irows.map((r, i) => ({ num: i + 1, itm_det: { txval: r.taxable_value, rt: r.rate, iamt: r.igst, csamt: 0 } })),
      })),
    })),
    b2cs: b2cs.map(r => ({
      sply_ty: r._inter ? 'INTER' : 'INTRA', pos: r._pos, typ: 'OE', rt: r.rate,
      txval: r.taxable_value, iamt: r.igst, camt: r.cgst, samt: r.sgst, csamt: 0,
    })),
    cdnr: [...group(cdnr, 'gstin')].map(([ctin, rows]) => ({
      ctin,
      nt: [...group(rows, 'note_number')].map(([ntNum, nrows]) => ({
        ntty: 'C', nt_num: ntNum, nt_dt: nrows[0]._ndt, val: nrows[0].note_value, pos: nrows[0]._pos,
        rchrg: 'N', inv_typ: 'R', itms: nrows.map(itm),
      })),
    })),
    nil: {
      inv: [
        { sply_ty: 'INTRAB2B', expt_amt: 0, nil_amt: r2(nilB2bIntra), ngsup_amt: 0 },
        { sply_ty: 'INTRB2B', expt_amt: 0, nil_amt: r2(nilB2bInter), ngsup_amt: 0 },
        { sply_ty: 'INTRAB2C', expt_amt: 0, nil_amt: r2(nilB2cIntra), ngsup_amt: 0 },
        { sply_ty: 'INTRB2C', expt_amt: 0, nil_amt: r2(nilB2cInter), ngsup_amt: 0 },
      ],
    },
    hsn: { hsn_b2b: hsnJson(hsnB2b), hsn_b2c: hsnJson(hsnB2c) },
    doc_issue: {
      doc_det: [
        { doc_num: 1, doc_typ: 'Invoices for outward supply', rows: inv.rows },
        { doc_num: 5, doc_typ: 'Credit Note', rows: cnDocs.rows },
      ].filter(d => d.rows.length).map(d => ({
        doc_num: d.doc_num, doc_typ: d.doc_typ,
        docs: d.rows.map((r, i) => ({ num: i + 1, from: r.from, to: r.to, totnum: r.total, cancel: r.cancelled, net_issue: r.net_issued })),
      })),
    },
  };

  const clean = rows => rows.map(r => Object.fromEntries(Object.entries(r).filter(([k]) => !k.startsWith('_'))));
  return {
    business: { name: input.business.name || '', gstin: ownGstin, state_code: ownCode },
    period: input.month,
    gstr1: { b2b: clean(b2b), b2cl: clean(b2cl), b2cs: clean(b2cs), cdnr: clean(cdnr), exemp, hsn_b2b: hsnB2b, hsn_b2c: hsnB2c, docs: [...inv.rows, ...cnDocs.rows] },
    gstr3b,
    reconciliation,
    issues,
    portal_json: portalJson,
  };
}

/**
 * GSTR-2B reconcile: the portal's 2B JSON (data.docdata.b2b[].{ctin, inv[]})
 * against the purchase bills of the month, matched on supplier GSTIN + bill
 * number (case and spaces ignored). Returns { matched, mismatched,
 * missing_in_books, missing_in_2b }.
 */
function reconcile2b(portal, purchases) {
  const key = (gstin, no) => `${String(gstin || '').toUpperCase()}|${String(no || '').replace(/\s+/g, '').toUpperCase()}`;
  const fromPortal = new Map();
  const b2b = portal?.data?.docdata?.b2b ?? portal?.docdata?.b2b ?? [];
  for (const s of b2b) {
    for (const i of s.inv || []) {
      const tax = (i.items || []).reduce((t, it) => t + Number(it.igst || 0) + Number(it.cgst || 0) + Number(it.sgst || 0), 0);
      fromPortal.set(key(s.ctin, i.inum), { gstin: s.ctin, supplier: s.trdnm || '', bill_no: i.inum, date: i.dt, value: r2(i.val), tax: r2(tax) });
    }
  }
  const out = { matched: [], mismatched: [], missing_in_books: [], missing_in_2b: [] };
  for (const p of purchases) {
    if (!p.supplier_gstin) continue;
    const k = key(p.supplier_gstin, p.bill_no);
    const ours = { gstin: p.supplier_gstin, supplier: p.supplier_name, bill_no: p.bill_no, date: iso(p.bill_date), value: r2(p.total), tax: r2(Number(p.cgst) + Number(p.sgst) + Number(p.igst)) };
    const theirs = fromPortal.get(k);
    if (!theirs) out.missing_in_2b.push(ours);
    else {
      fromPortal.delete(k);
      (Math.abs(theirs.tax - ours.tax) < 1 ? out.matched : out.mismatched).push({ ...ours, portal_tax: theirs.tax, portal_value: theirs.value });
    }
  }
  out.missing_in_books = [...fromPortal.values()];
  return out;
}

module.exports = { classify, buildHsn, buildDocs, buildPack, reconcile2b, B2CL_LIMIT, posLabel };
