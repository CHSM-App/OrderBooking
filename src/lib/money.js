// The money engine: how an order (and, from Phase 2, an invoice) is priced.
// One module, mirrored line for line by frontend/lib/core/money.dart; the
// same cases run in test/unit/money.test.js and the app's money_test.dart.
//
// The server always recomputes with this and ignores totals sent by the
// client. Prices come from the order line, or, when staff may not edit prices,
// from the catalogue / the shop's price list (services/orders.js).
//
// Everything runs in integer paise. For each line:
//   1. units  = quantity x qpb + loose (pieces), when the unit has a box size;
//               otherwise units = quantity and loose must be 0.
//   2. gross  = round(price x units / qpb): the price is per box, so with no
//               loose pieces this is exactly price x quantity.
//   3. the line's own discount (% or ₹) gives net.
//   4. the order discount (% or ₹) is spread over the lines in proportion to
//      net, odd paise to the largest remainders, so it stays BEFORE tax.
//   5. with GST on and a rate: inclusive price -> taxable = round(x * 100 / (100 + rate)),
//      tax = x - taxable; exclusive -> taxable = x, tax = round(x * rate / 100).
// Order totals are the sums of the lines. CGST/SGST vs IGST is split at
// invoice time (Phase 2).

const GST_RATES = [0, 0.25, 3, 5, 12, 18, 28, 40];

const toPaise = rupees => Math.round(Number(rupees) * 100);
const toRupees = paise => paise / 100;

// Math.round rounds .5 up for positives, which every amount here is.
const pct = (paise, percent) => Math.round((paise * percent) / 100);

// Spreads `total` paise over `weights` in proportion; the parts add up exactly.
function spread(total, weights) {
  const sum = weights.reduce((a, b) => a + b, 0);
  if (!total || !sum) return weights.map(() => 0);
  const exact = weights.map(w => (total * w) / sum);
  const parts = exact.map(Math.floor);
  let left = total - parts.reduce((a, b) => a + b, 0);
  const order = exact.map((x, i) => [x - Math.floor(x), i]).sort((a, b) => b[0] - a[0] || a[1] - b[1]);
  for (let k = 0; left > 0; k++, left--) parts[order[k][1]]++;
  return parts;
}

// lines: [{ price, quantity, loose_qty?, qty_per_box?, discount_pct?, discount_amount?, tax_rate?, inclusive? }]
//   price and discount_amount in rupees; discount_pct and the order's are percentages.
// opts: { gst, discount_pct, discount_amount } (the order-level discount, % or ₹).
// Returns paise: { lines: [{ units, gross, line_discount, order_discount, taxable, tax, total }],
//                  subtotal, discount, taxable, tax, total }.
function priceOrder(lines, { gst = false, discount_pct: orderPct = 0, discount_amount: orderAmount = 0 } = {}) {
  const priced = lines.map(l => {
    const qpb = l.qty_per_box || null;
    const loose = l.loose_qty || 0;
    if (loose && !qpb) throw new RangeError('loose pieces need a box size');
    const units = qpb ? l.quantity * qpb + loose : l.quantity;
    const gross = qpb ? Math.round((toPaise(l.price) * units) / qpb) : toPaise(l.price) * l.quantity;
    const wanted = l.discount_pct ? pct(gross, l.discount_pct) : toPaise(l.discount_amount || 0);
    const lineDiscount = Math.min(Math.max(wanted, 0), gross);
    return { units, gross, line_discount: lineDiscount, net: gross - lineDiscount };
  });

  const netSum = priced.reduce((s, l) => s + l.net, 0);
  const orderDiscount = Math.min(orderPct ? pct(netSum, orderPct) : toPaise(orderAmount || 0), netSum);
  const shares = spread(Math.max(orderDiscount, 0), priced.map(l => l.net));

  const out = priced.map((l, i) => {
    const x = l.net - shares[i];
    const rate = gst && lines[i].tax_rate != null ? Number(lines[i].tax_rate) : 0;
    let taxable = x;
    let tax = 0;
    if (rate) {
      if (lines[i].inclusive) {
        taxable = Math.round((x * 100) / (100 + rate));
        tax = x - taxable;
      } else {
        tax = pct(x, rate);
      }
    }
    return { units: l.units, gross: l.gross, line_discount: l.line_discount, order_discount: shares[i], taxable, tax, total: taxable + tax };
  });

  const sum = k => out.reduce((s, l) => s + l[k], 0);
  return {
    lines: out,
    subtotal: sum('gross'),
    discount: sum('line_discount') + sum('order_discount'),
    taxable: sum('taxable'),
    tax: sum('tax'),
    total: sum('total'),
  };
}

// A unit's price for a shop, in rupees (null when the unit has no price):
// the shop's price list fixed price if there is one, else the unit price
// adjusted by the list's %, else the unit price. Rounded to the paisa.
function listPrice(unitPrice, adjustPct, fixedPrice) {
  if (fixedPrice != null) return Number(fixedPrice);
  if (unitPrice == null) return null;
  return toRupees(Math.round((toPaise(unitPrice) * (100 + Number(adjustPct || 0))) / 100));
}

// Signed round-off to the nearest rupee, half up (Billing's computeRoundOff,
// in paise). 0 when the company has round-off off. Used by invoices (Phase 2).
const roundOff = (totalPaise, enabled) => (enabled ? Math.round(totalPaise / 100) * 100 - totalPaise : 0);

module.exports = { GST_RATES, toPaise, toRupees, spread, priceOrder, listPrice, roundOff };
