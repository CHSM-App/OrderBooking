// The order body the app sends (its Order model), checked and normalized.
// Shared by POST /api/orders and POST /api/quotations. Client totals are
// ignored: the server prices with src/lib/money.js. New fields (loose_qty,
// discounts, notes, price_list_id, delivery_date) are optional, so older app versions keep working.
const v = require('./validate');

// A % and a ₹ discount on the same line or order is ambiguous: refuse it.
const oneDiscount = (o, name) => !v.isBlank(o.discount_pct) && Number(o.discount_pct) !== 0
  && !v.isBlank(o.discount_amount) && Number(o.discount_amount) !== 0 && `${name}: give a % or a ₹ discount, not both`;
const num0 = val => (v.isBlank(val) ? 0 : Number(val));

function parse(b) {
  const items = b.items;
  v.assert(
    v.id(b.shop_id, 'shop_id', { required: true }),
    v.id(b.employee_id, 'employee_id'),
    v.num(b.discount_pct, 'discount_pct', { min: 0, max: 100, decimals: 2 }),
    v.money(b.discount_amount, 'discount_amount'),
    oneDiscount(b, 'order'),
    v.str(b.notes, 'notes', { max: 500 }),
    v.int(b.price_list_id, 'price_list_id', { min: 0, max: 2147483647 }),
    // Never refused for being past: an order synced late would be lost.
    v.str(b.delivery_date, 'delivery_date', { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'delivery_date must be YYYY-MM-DD' }),
    v.arr(items, 'items', { min: 1, max: 200 }),
    ...(Array.isArray(items) ? items.flatMap((it, i) => [
      v.id(it.product_id, `items[${i}].product_id`, { required: true }),
      v.id(it.sub_item_id, `items[${i}].sub_item_id`),
      v.int(it.quantity, `items[${i}].quantity`, { required: true, min: 0, max: 1000000 }),
      v.int(it.loose_qty, `items[${i}].loose_qty`, { min: 0, max: 1000000 }),
      num0(it.quantity) === 0 && num0(it.loose_qty) === 0 && `items[${i}]: quantity is required`,
      v.money(it.price, `items[${i}].price`, { required: true }),
      v.num(it.discount_pct, `items[${i}].discount_pct`, { min: 0, max: 100, decimals: 2 }),
      v.money(it.discount_amount, `items[${i}].discount_amount`),
      oneDiscount(it, `items[${i}]`),
    ]) : []),
  );
  return {
    shop_id: Number(b.shop_id),
    employee_id: v.isBlank(b.employee_id) ? null : Number(b.employee_id),
    discount_pct: num0(b.discount_pct),
    discount_amount: num0(b.discount_amount),
    notes: v.blankToNull(b.notes),
    // Absent: the shop's list; 0: unit prices (orders.priceLines).
    price_list_id: v.isBlank(b.price_list_id) ? null : Number(b.price_list_id),
    delivery_date: v.blankToNull(b.delivery_date),
    items: items.map(it => ({
      product_id: Number(it.product_id),
      sub_item_id: v.isBlank(it.sub_item_id) ? null : Number(it.sub_item_id),
      quantity: Number(it.quantity),
      loose_qty: num0(it.loose_qty),
      price: Number(it.price),
      discount_pct: num0(it.discount_pct),
      discount_amount: num0(it.discount_amount),
    })),
  };
}

module.exports = { parse };
