// Units, tax, price lists, order pricing and cancelling (FEATURE_PLAN.md Phase 1).
const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');

let admin;
let emp;
let productId;
let u250;
let u500;
let shopId;
let listId;
before(async () => {
  await reset();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const order = (extra = {}) => request(app).post('/api/orders').set(bearer(emp.accessToken)).send({
  shop_id: shopId, notes: 'check', ...extra,
  items: [{ product_id: productId, sub_item_id: u250, quantity: 2, loose_qty: 3, price: 125, discount_pct: 10 },
    { product_id: productId, sub_item_id: u500, quantity: 1, price: 230 }],
});
const mine = async id => (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body.find(o => o.order_id === id);

describe('catalogue', () => {
  test('a product with units and tax; a unit is updated in place', async () => {
    const r = await request(app).post('/api/products').set(bearer(admin.accessToken)).send({
      product_name: 'Tea', quantity_per_box: 12, hsn_code: '0902', tax_rate: 5,
      subtypes: [{ measuring_unit: 'g', available_unit: 250, price: 120, quantity_per_box: 12, mrp: 15 },
        { measuring_unit: 'g', available_unit: 500, price: 230, quantity_per_box: 6 }],
    }).expect(201);
    productId = r.body.product_id;
    let p = (await request(app).get('/api/products').set(bearer(emp.accessToken))).body.find(x => x.product_id === productId);
    assert.equal(p.tax_rate, 5);
    assert.equal(p.hsn_code, '0902');
    [u250, u500] = p.subtypes.map(s => s.sub_item_id);
    assert.equal(p.subtypes[0].mrp, 15);

    await request(app).post('/api/products').set(bearer(admin.accessToken)).send({ product_id: productId, product_name: 'Tea',
      subtypes: [{ sub_item_id: u250, measuring_unit: 'g', available_unit: 250, price: 125 }] }).expect(200);
    p = (await request(app).get('/api/products').set(bearer(emp.accessToken))).body.find(x => x.product_id === productId);
    assert.equal(p.subtypes.length, 2, 'updated, not added');
    assert.equal(p.subtypes[0].price, 125);
    assert.equal(p.subtypes[0].mrp, 15, 'a field left out is kept');
    assert.equal(p.tax_rate, 5, 'an older app without tax fields cannot wipe them');

    await request(app).post('/api/products').set(bearer(admin.accessToken)).send({ product_name: 'Bad', tax_rate: 7 }).expect(400);
    await request(app).post('/api/products').set(bearer(admin.accessToken)).send({ product_name: 'Bad', hsn_code: '12345' }).expect(400);
  });

  test('a price list for a shop; names are unique', async () => {
    const r = await request(app).post('/api/price-lists').set(bearer(admin.accessToken))
      .send({ name: 'Wholesale', adjust_pct: -10, items: [{ sub_item_id: u500, price: 200 }] }).expect(201);
    listId = r.body.price_list_id;
    await request(app).post('/api/price-lists').set(bearer(admin.accessToken)).send({ name: 'Wholesale' }).expect(409);
    await request(app).post('/api/price-lists').set(bearer(emp.accessToken)).send({ name: 'X' }).expect(403);
    const lists = (await request(app).get('/api/price-lists').set(bearer(emp.accessToken))).body;
    assert.deepEqual(lists.map(l => l.items.length), [1]);

    const s = await request(app).post('/api/shops').set(bearer(emp.accessToken)).field('shop_name', 'Priced Shop').field('type', '1').expect(201);
    shopId = s.body.shop_id;
    await request(app).put(`/api/shops/${shopId}`).set(bearer(admin.accessToken)).send({ shop_name: 'Priced Shop', price_list_id: listId }).expect(200);
  });
});

describe('order pricing', () => {
  test('boxes + pieces, line and order discounts, priced by the server', async () => {
    const r = await order({ discount_amount: 5 }).expect(201);
    const o = await mine(r.body.order_id);
    // 250g: 125 x 27 / 12 = 281.25, 10% off = 28.13 -> 253.12; 500g: 230; minus ₹5 spread.
    assert.equal(o.subtotal, 511.25);
    assert.equal(o.total_price, 478.12);
    assert.equal(o.discount_total, 33.13);
    assert.equal(o.items[0].loose_qty, 3);
    assert.equal(o.items[0].list_price, 112.5, 'unit 125 less the list\'s 10%');
    assert.equal(o.items[1].list_price, 200, 'the fixed price');
    assert.equal(o.status, 'booked');
    assert.equal(o.notes, 'check');
  });

  test('staff who may not edit prices get list prices and no discounts; GST is added', async () => {
    const pool = await getPool();
    await pool.request().query("UPDATE order_book.company SET staff_can_edit_price = 0, gst_enabled = 1, gstin_no = '27AAPFU0939F1ZV' WHERE company_id = 'C00001'");
    try {
      const r = await order({ discount_amount: 5 }).expect(201);
      const o = await mine(r.body.order_id);
      assert.equal(o.items[0].price, 112.5);
      assert.equal(o.items[1].price, 200);
      assert.equal(o.discount_total, 0);
      // 112.5 x 27 / 12 = 253.13 (253.125 rounds up); tax 5%: 12.66 + 10.00.
      assert.equal(o.tax_amount, 22.66);
      assert.equal(o.total_price, 475.79);
      assert.equal(o.items[0].hsn_code, '0902');
      assert.equal(o.items[0].tax_rate, 5);
    } finally {
      await pool.request().query("UPDATE order_book.company SET staff_can_edit_price = 1, gst_enabled = 0 WHERE company_id = 'C00001'");
    }
  });

  test('bad lines are refused; older apps without the new fields still work', async () => {
    const send = items => request(app).post('/api/orders').set(bearer(emp.accessToken)).send({ shop_id: shopId, items });
    await send([{ product_id: productId, sub_item_id: u250, quantity: 1, loose_qty: 12, price: 125 }]).expect(400);
    await send([{ product_id: productId, sub_item_id: u250, quantity: 1, price: 125, discount_pct: 5, discount_amount: 1 }]).expect(400);
    await send([{ product_id: productId, sub_item_id: u250, quantity: 0, price: 125 }]).expect(400);
    const old = await send([{ product_id: productId, sub_item_id: u250, quantity: 3, price: 125 }]).expect(201);
    assert.equal((await mine(old.body.order_id)).total_price, 375);
  });
});

describe('price list per order (staff may not edit prices)', () => {
  let retailId;
  let foreignId;
  const staffPrices = on => getPool().then(p => p.request()
    .query(`UPDATE order_book.company SET staff_can_edit_price = ${on ? 1 : 0} WHERE company_id = 'C00001'`));
  before(async () => {
    retailId = (await request(app).post('/api/price-lists').set(bearer(admin.accessToken))
      .send({ name: 'Retail', adjust_pct: 20 }).expect(201)).body.price_list_id;
    foreignId = (await (await getPool()).request().query(`INSERT INTO order_book.price_lists (company_id, name, adjust_pct)
      OUTPUT inserted.price_list_id VALUES ('C00002', N'Foreign', 50)`)).recordset[0].price_list_id;
    await staffPrices(false);
  });
  after(() => staffPrices(true));

  test('a picked list prices the order and is stored; none: the shop\'s list; 0: unit prices', async () => {
    const picked = await mine((await order({ price_list_id: retailId }).expect(201)).body.order_id);
    assert.equal(picked.price_list_id, retailId);
    assert.deepEqual(picked.items.map(i => i.price), [150, 276], 'unit prices + 20%');
    const own = await mine((await order().expect(201)).body.order_id);
    assert.equal(own.price_list_id, listId);
    assert.deepEqual(own.items.map(i => i.price), [112.5, 200]);
    const plain = await mine((await order({ price_list_id: 0 }).expect(201)).body.order_id);
    assert.equal(plain.price_list_id, null);
    assert.deepEqual(plain.items.map(i => i.price), [125, 230]);
    await order({ price_list_id: -1 }).expect(400);
  });

  test('another company\'s list falls back to the shop\'s, never a 4xx (offline sync)', async () => {
    const o = await mine((await order({ price_list_id: foreignId }).expect(201)).body.order_id);
    assert.equal(o.price_list_id, listId);
    assert.deepEqual(o.items.map(i => i.price), [112.5, 200]);
  });

  test('a line given free stays at 0 with no discount', async () => {
    const r = await request(app).post('/api/orders').set(bearer(emp.accessToken)).send({ shop_id: shopId,
      items: [{ product_id: productId, sub_item_id: u250, quantity: 1, price: 0, discount_pct: 5 },
        { product_id: productId, sub_item_id: u500, quantity: 1, price: 999 }] }).expect(201);
    const [free, paid] = (await mine(r.body.order_id)).items;
    assert.deepEqual([free.price, free.discount_pct, free.total_price, free.scheme_id], [0, 0, 0, null]);
    assert.equal(free.list_price, 112.5, 'what it would have cost');
    assert.equal(paid.price, 200, 'a paid line is still re-priced');
  });

  test('a quotation keeps its list, and converting uses it', async () => {
    const qt = (await request(app).post('/api/quotations').set(bearer(emp.accessToken)).send({ shop_id: shopId, price_list_id: retailId,
      items: [{ product_id: productId, sub_item_id: u500, quantity: 1, price: 230 }] }).expect(201)).body;
    const got = (await request(app).get(`/api/quotations/${qt.quotation_id}`).set(bearer(emp.accessToken)).expect(200)).body;
    assert.equal(got.price_list_id, retailId);
    assert.equal(got.lines[0].price, 276);
    const conv = (await request(app).post(`/api/quotations/${qt.quotation_id}/convert`).set(bearer(emp.accessToken)).expect(201)).body;
    const o = await mine(conv.order_id);
    assert.equal(o.price_list_id, retailId);
    assert.equal(o.items[0].price, 276);
  });

  test('a deleted list falls back to the shop\'s', async () => {
    await request(app).delete(`/api/price-lists/${retailId}`).set(bearer(admin.accessToken)).expect(200);
    const o = await mine((await order({ price_list_id: retailId }).expect(201)).body.order_id);
    assert.equal(o.price_list_id, listId);
    assert.deepEqual(o.items.map(i => i.price), [112.5, 200]);
  });
});

describe('cancelling', () => {
  test('cancel, then delivery is refused; a delivered order cannot be cancelled', async () => {
    const a = (await order()).body.order_id;
    const b = (await order()).body.order_id;
    await request(app).post(`/api/orders/${a}/cancel`).set(bearer(emp.accessToken)).send({ reason: 'Shop closed' }).expect(200);
    const o = (await request(app).get('/api/orders').set(bearer(admin.accessToken))).body.find(x => x.order_id === a);
    assert.equal(o.status, 'cancelled');
    assert.equal(o.cancel_reason, 'Shop closed');
    await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken)).send([{ order_id: a, delivered_on: '2026-12-24' }]).expect(404);
    const again = await request(app).post(`/api/orders/${a}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'x' }).expect(409);
    assert.equal(again.body.code, 'ORDER_NOT_CANCELLABLE');
    await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken)).send([{ order_id: b, delivered_on: '2026-12-24' }]).expect(200);
    await request(app).post(`/api/orders/${b}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'late' }).expect(409);
  });

  test('deleting a price list unassigns its shops', async () => {
    await request(app).delete(`/api/price-lists/${listId}`).set(bearer(admin.accessToken)).expect(200);
    const shop = (await request(app).get('/api/shops').set(bearer(admin.accessToken))).body.find(s => s.shop_id === shopId);
    assert.equal(shop.price_list_id, null);
  });
});
