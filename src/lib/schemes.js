// Trade schemes (FEATURE_PLAN.md Phase 9): which discount each line gets and
// which free lines an order earns, decided before lib/money.js prices it, so
// GST is on the discounted value and a free line is price 0. Pure: no
// database. Mirrored line for line in frontend/lib/core/schemes.dart;
// test/unit/schemes.test.js and the app's test/core/schemes_test.dart run the
// same cases.
//
// - A scheme counts on `date` between starts_on and ends_on, for the shop's
//   region and outlet type when it names them. Lower scheme_id first.
// - Quantities are boxes for a unit with a box size, else pieces. qty_pct
//   slabs count part boxes; free and per_box count whole boxes only.
// - Line discount (qty_pct, per_box): the scheme worth most on the line wins
//   (a tie: the lower scheme_id) and replaces any typed line discount, so the
//   SO cannot change it.
// - free: the first free scheme on a unit that earns something adds one
//   price-0 line: every whole buy_qty earns free_qty of the free unit. A
//   price-0 line (one given free by hand) earns nothing.
// - value_pct: the highest % reached by the order's gross value (before any
//   discount) is the order discount, replacing a typed one.

const { toPaise } = require('./money');

const counts = (s, date, shop) => s.starts_on <= date && (!s.ends_on || date <= s.ends_on)
  && (s.region_id == null || s.region_id === shop.region_id)
  && (s.outlet_type == null || s.outlet_type === shop.outlet_type);

const forLine = (s, l) => (s.sub_item_id != null ? s.sub_item_id === l.sub_item_id : s.product_id === l.product_id);

const unitsOf = l => (l.qty_per_box ? l.quantity * l.qty_per_box + (l.loose_qty || 0) : l.quantity);
const grossOf = l => (l.qty_per_box ? Math.round((toPaise(l.price) * unitsOf(l)) / l.qty_per_box) : toPaise(l.price) * l.quantity);
const wholeBoxes = l => (l.qty_per_box ? Math.floor(unitsOf(l) / l.qty_per_box) : l.quantity);

// The % of the highest slab whose min is reached, else 0.
function slabPct(slabs, value) {
  let best = null;
  for (const s of slabs || []) if (value >= s.min && (!best || s.min > best.min)) best = s;
  return best ? Number(best.pct) : 0;
}

// What scheme s takes off line l, in paise, and how (0 = it does not apply).
function worth(s, l) {
  const gross = grossOf(l);
  if (s.kind === 'qty_pct') {
    const p = slabPct(s.slabs, l.qty_per_box ? unitsOf(l) / l.qty_per_box : l.quantity);
    return { pct: p, paise: Math.round((gross * p) / 100) };
  }
  return { paise: Math.min(toPaise(s.amount) * wholeBoxes(l), gross) };
}

/**
 * lines: priced-to-be lines [{ product_id, sub_item_id, quantity, loose_qty,
 *   qty_per_box, price, discount_pct, discount_amount, ... }] (rupees).
 * schemes: [{ scheme_id, name, kind, product_id, sub_item_id, buy_qty,
 *   free_sub_item_id, free_qty, slabs: [{ min, pct }], amount, region_id,
 *   outlet_type, starts_on, ends_on }] (dates 'YYYY-MM-DD').
 * ctx: { date, shop: { region_id, outlet_type }, units: Map(sub_item_id ->
 *   { product_id, qty_per_box }) for free units other than the bought one }.
 * order: the typed { discount_pct, discount_amount }.
 * -> { lines: paid lines (each with scheme_id) then free lines (free: true),
 *      order: { discount_pct, discount_amount }, applied: [{ scheme_id, name, kind }] }.
 */
function applySchemes(lines, schemes, { date, shop, units = new Map() }, order = {}) {
  const live = schemes.filter(s => counts(s, date, shop)).sort((a, b) => a.scheme_id - b.scheme_id);
  const applied = new Map();
  const use = s => applied.set(s.scheme_id, { scheme_id: s.scheme_id, name: s.name, kind: s.kind });

  const paid = lines.map(l => {
    let best = null;
    for (const s of live) {
      if ((s.kind !== 'qty_pct' && s.kind !== 'per_box') || !forLine(s, l)) continue;
      const w = worth(s, l);
      if (w.paise > 0 && (!best || w.paise > best.w.paise)) best = { s, w };
    }
    if (!best) return { ...l, scheme_id: null };
    use(best.s);
    return best.s.kind === 'qty_pct'
      ? { ...l, discount_pct: best.w.pct, discount_amount: 0, scheme_id: best.s.scheme_id }
      : { ...l, discount_pct: 0, discount_amount: best.w.paise / 100, scheme_id: best.s.scheme_id };
  });

  const free = [];
  for (const l of lines) {
    if (toPaise(l.price) === 0) continue; // free goods earn no more free goods
    for (const s of live) {
      if (s.kind !== 'free' || s.sub_item_id !== l.sub_item_id) continue;
      const sets = Math.floor(wholeBoxes(l) / s.buy_qty);
      const sub = s.free_sub_item_id ?? s.sub_item_id;
      const u = sub === l.sub_item_id ? { product_id: l.product_id, qty_per_box: l.qty_per_box } : units.get(sub);
      if (!sets || !u) continue;
      free.push({
        product_id: u.product_id, sub_item_id: sub, quantity: sets * s.free_qty, loose_qty: 0,
        qty_per_box: u.qty_per_box ?? null, price: 0, discount_pct: 0, discount_amount: 0, scheme_id: s.scheme_id, free: true,
      });
      use(s);
      break;
    }
  }

  const gross = lines.reduce((sum, l) => sum + grossOf(l), 0) / 100;
  let best = null;
  for (const s of live) {
    if (s.kind !== 'value_pct') continue;
    const p = slabPct(s.slabs, gross);
    if (p > 0 && (!best || p > best.p)) best = { s, p };
  }
  if (best) use(best.s);
  return {
    lines: [...paid, ...free],
    order: best ? { discount_pct: best.p, discount_amount: 0 } : { discount_pct: order.discount_pct || 0, discount_amount: order.discount_amount || 0 },
    applied: [...applied.values()],
  };
}

module.exports = { applySchemes, slabPct };
