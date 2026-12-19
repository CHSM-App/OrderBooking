// Order money rules — one module, mirrored by the app's order form.
// Prices are entered per order line by the salesperson (negotiated), so the
// server cannot look them up; it recomputes every total from price x quantity
// and ignores client-sent totals (they were trusted as-is before).
// Arithmetic runs in integer paise, so no float drift and no rounding of
// intermediate values: price has at most 2 decimals and quantity is whole,
// which makes every line and the sum exact.

const toPaise = rupees => Math.round(Number(rupees) * 100);
const toRupees = paise => paise / 100;

const lineTotal = (price, quantity) => toRupees(toPaise(price) * quantity);

function orderTotal(lines) {
  return toRupees(lines.reduce((sum, l) => sum + toPaise(l.price) * l.quantity, 0));
}

module.exports = { lineTotal, orderTotal, toPaise };
