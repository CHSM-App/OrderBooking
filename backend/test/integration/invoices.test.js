// Invoicing: office and van-sale series (FEATURE_PLAN.md Phase 2).
const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { fyOf } = require('../../src/lib/numbering');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
const today = () => nowIst().toISOString().slice(0, 10);
const yy = () => String(fyOf(today())).padStart(2, '0');

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const placeOrder = async (qty = 2) => (await request(app).post('/api/orders').set(bearer(emp.accessToken))
  .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: qty, price: 100 }] })
  .expect(201)).body.order_id;
const setCompany = sql => getPool().then(p => p.request().query(`UPDATE order_book.company SET ${sql} WHERE company_id = 'C00001'`));

describe('office invoices', () => {
  test('need invoicing on; numbers are consecutive per financial year', async () => {
    const o1 = await placeOrder();
    const off = await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o1 }).expect(409);
    assert.equal(off.body.code, 'INVOICING_OFF');

    await setCompany('invoicing_enabled = 1');
    const o2 = await placeOrder();
    const [a, b] = await Promise.all([
      request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o1 }),
      request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o2 }),
    ]);
    assert.equal(a.status, 201);
    assert.equal(b.status, 201);
    const nos = (await request(app).get('/api/invoices').set(bearer(admin.accessToken))).body.map(i => i.invoice_no).sort();
    assert.deepEqual(nos, [`INV/${yy()}/0001`, `INV/${yy()}/0002`]);

    const inv = (await request(app).get(`/api/invoices/${a.body.invoice_id}`).set(bearer(admin.accessToken))).body;
    assert.equal(Number(inv.total), 200);
    assert.equal(inv.supply_type, 'B2C');
    assert.equal(inv.items.length, 1);
    await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o1 }).expect(409);
    await request(app).post('/api/invoices').set(bearer(emp.accessToken)).send({ order_id: o1 }).expect(403);

    // The shared link: this invoice only, no sign-in, A4 or A5.
    const page = await request(app).get(`/i/${inv.receipt_token}?p=a5`).expect(200);
    assert.match(page.text, new RegExp(`INV/${yy()}/0001|INV/${yy()}/0002`));
    assert.match(page.text, /size:A5/);
    await request(app).get('/i/AAAAAAAAAAAAAAAA').expect(404);
    await request(app).get('/i/not-a-token').expect(404);
  });

  test('short supply: fewer boxes, never more', async () => {
    const o = await placeOrder(5);
    const items = (await request(app).get('/api/orders').set(bearer(admin.accessToken))).body.find(x => x.order_id === o).items;
    await request(app).post('/api/invoices').set(bearer(admin.accessToken))
      .send({ order_id: o, lines: [{ order_item_id: items[0].order_item_id, quantity: 6 }] }).expect(400);
    const r = await request(app).post('/api/invoices').set(bearer(admin.accessToken))
      .send({ order_id: o, lines: [{ order_item_id: items[0].order_item_id, quantity: 3 }] }).expect(201);
    const inv = (await request(app).get(`/api/invoices/${r.body.invoice_id}`).set(bearer(admin.accessToken))).body;
    assert.equal(Number(inv.total), 300);
  });

  test('delivery needs an invoice while invoicing is on; cancel frees the order', async () => {
    const o = await placeOrder();
    const blocked = await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken))
      .send([{ order_id: o, delivered_on: today() }]).expect(409);
    assert.equal(blocked.body.code, 'INVOICE_REQUIRED');
    const r = await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o }).expect(201);
    const order = (await request(app).get('/api/orders').set(bearer(admin.accessToken))).body.find(x => x.order_id === o);
    assert.equal(order.status, 'invoiced');
    await request(app).post(`/api/invoices/${r.body.invoice_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'wrong rate' }).expect(200);
    await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o }).expect(201);
    await request(app).post('/api/orders/deliver').set(bearer(admin.accessToken)).send([{ order_id: o, delivered_on: today() }]).expect(200);
  });
});

describe('van sales', () => {
  const sale = (no, clientId, extra = {}) => request(app).post('/api/invoices/van').set(bearer(emp.accessToken)).send({
    client_invoice_id: clientId, invoice_no: no, invoice_date: today(), device_id: 'phone-1', shop_id: id.shopA,
    client_total: 250, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 2, price: 125 }], ...extra,
  });

  test('one phone per series; replays and duplicate numbers', async () => {
    const off = await sale(`V${id.empA}/${yy()}/0001`, 'van-1');
    assert.equal(off.status, 403, 'van sales off');
    await setCompany('van_sales_enabled = 1');

    const s = await request(app).get('/api/invoices/series?device_id=phone-1').set(bearer(emp.accessToken)).expect(200);
    assert.deepEqual(s.body, {
      series: `V${id.empA}`, fy: fyOf(today()), last_seq: 0,
      receipts: { series: `R${id.empA}`, fy: fyOf(today()), last_seq: 0 },
      credit_notes: { series: `C${id.empA}`, fy: fyOf(today()), last_seq: 0 },
    });
    const other = await request(app).get('/api/invoices/series?device_id=phone-2').set(bearer(emp.accessToken)).expect(403);
    assert.equal(other.body.code, 'SERIES_OTHER_DEVICE');
    // The SO moves it to the new phone themselves; the old phone is then refused. And back.
    const claim = dev => request(app).post('/api/invoices/series/claim').set(bearer(emp.accessToken)).send({ device_id: dev });
    await claim('phone-2').expect(200);
    await request(app).get('/api/invoices/series?device_id=phone-2').set(bearer(emp.accessToken)).expect(200);
    await request(app).get('/api/invoices/series?device_id=phone-1').set(bearer(emp.accessToken)).expect(403);
    await claim('phone-1').expect(200);
    await claim('').expect(400);

    const first = await sale(`V${id.empA}/${yy()}/0001`, 'van-1').expect(201);
    assert.equal(first.body.total_mismatch, false);
    const replay = await sale(`V${id.empA}/${yy()}/0001`, 'van-1').expect(200);
    assert.equal(replay.body.invoice_id, first.body.invoice_id);
    const dup = await sale(`V${id.empA}/${yy()}/0001`, 'van-2').expect(409);
    assert.equal(dup.body.code, 'INVOICE_NO_TAKEN');
    const wrong = await sale(`V999/${yy()}/0002`, 'van-3').expect(400);
    assert.equal(wrong.body.code, 'INVOICE_NO_INVALID');

    // The sale's order exists, delivered and invoiced.
    const orders = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body;
    assert.ok(orders.some(o => o.localOrderId === 'van-1' && o.status === 'delivered' && o.invoice_id === first.body.invoice_id));

    // The admin frees the series for a new phone.
    await request(app).post('/api/invoices/series/release').set(bearer(admin.accessToken)).send({ employee_id: id.empA }).expect(200);
    const moved = await request(app).get('/api/invoices/series?device_id=phone-2').set(bearer(emp.accessToken)).expect(200);
    assert.equal(moved.body.last_seq, 1);
  });

  test('the server keeps its own total and flags the difference', async () => {
    const r = await sale(`V${id.empA}/${yy()}/0002`, 'van-4', { client_total: 999 }).expect(201);
    assert.equal(r.body.total_mismatch, true);
    assert.equal(r.body.total, 250);
  });

  test('held items: the sale that delivers them closes their booked order, and nothing else', async () => {
    const held = await placeOrder(4);
    // The office invoiced this one while the phone was offline.
    const invoiced = await placeOrder(1);
    await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: invoiced }).expect(201);
    const shop2 = (await getPool().then(p => p.request().query(`INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type)
      OUTPUT inserted.shop_id SELECT N'Shop A3', region_id, company_id, 0, 1 FROM dbo.shop_details WHERE shop_id = ${id.shopA}`))).recordset[0].shop_id;
    const otherShop = (await request(app).post('/api/orders').set(bearer(emp.accessToken))
      .send({ shop_id: shop2, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 1, price: 100 }] }).expect(201)).body.order_id;

    await sale(`V${id.empA}/${yy()}/0003`, 'van-held', { close_order_ids: ['x'] }).expect(400);
    const r = await sale(`V${id.empA}/${yy()}/0003`, 'van-held', { close_order_ids: [held, invoiced, otherShop] }).expect(201);
    const mine = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body;
    const of = orderId => mine.find(o => o.order_id === orderId);
    assert.equal(of(held).status, 'cancelled');
    assert.equal(of(held).cancel_reason, `Delivered on invoice V${id.empA}/${yy()}/0003`);
    assert.equal(of(invoiced).status, 'invoiced', 'no longer open: left alone, and the sale still stands');
    assert.equal(of(otherShop).status, 'booked', 'another shop');

    const note = (await request(app).get('/api/notifications').set(bearer(admin.accessToken))).body
      .find(n => n.type === 'invoice.van' && n.ref_id === r.body.invoice_id);
    assert.match(note.body, new RegExp(`#${invoiced}.*double delivery`));
    assert.doesNotMatch(note.body, new RegExp(`#${held}\\b`));
  });

  test('a booked order invoiced at delivery: that same order, delivered, no second one', async () => {
    const o = (await request(app).post('/api/orders').set(bearer(emp.accessToken)).send({
      localOrderId: 'booked-1', shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 3, price: 100 }],
    }).expect(201)).body.order_id;
    const deliver = (no, clientId) => request(app).post('/api/invoices/van').set(bearer(emp.accessToken)).send({
      client_invoice_id: clientId, invoice_no: no, invoice_date: today(), device_id: 'phone-1', order_id: o, client_total: 300,
    });
    const r = await deliver(`V${id.empA}/${yy()}/0004`, 'van-booked').expect(201);
    assert.equal(r.body.total, 300);
    assert.equal((await deliver(`V${id.empA}/${yy()}/0004`, 'van-booked').expect(200)).body.invoice_id, r.body.invoice_id, 'replay');
    assert.equal((await deliver(`V${id.empA}/${yy()}/0005`, 'van-again').expect(409)).body.code, 'ORDER_INVOICED');

    const mine = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body;
    const booked = mine.find(x => x.order_id === o);
    assert.equal(booked.status, 'delivered');
    assert.equal(booked.invoice_id, r.body.invoice_id);
    assert.ok(!mine.some(x => x.localOrderId === 'van-booked'), 'no van-sale order of its own');
  });

  test('an open order from an earlier month still reaches the phone', async () => {
    const open = await placeOrder();
    const closed = await placeOrder();
    await getPool().then(p => p.request().query(`
      UPDATE order_book.orders SET order_date = DATEADD(MONTH, -2, order_date) WHERE order_id IN (${open}, ${closed});
      UPDATE order_book.orders SET cancelled_at = SYSUTCDATETIME() WHERE order_id = ${closed};`));
    const mine = (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken))).body;
    assert.ok(mine.some(o => o.order_id === open), 'still booked: held for the next visit');
    assert.ok(!mine.some(o => o.order_id === closed), 'closed and older than this month');
  });
});

describe('paged lists', () => {
  const get = (path, qs) => request(app).get(`${path}?${qs}`).set(bearer(admin.accessToken)).expect(200).then(r => r.body);

  test('invoices: pages follow the full list without overlap; q finds by number or shop', async () => {
    const all = await get('/api/invoices', '');
    assert.ok(all.length >= 3, 'earlier tests made invoices');
    const pages = [...await get('/api/invoices', 'limit=2'), ...await get('/api/invoices', 'limit=2&offset=2')];
    assert.deepEqual(pages.map(i => i.invoice_id), all.slice(0, 4).map(i => i.invoice_id));
    const byNo = await get('/api/invoices', `q=${encodeURIComponent(all[0].invoice_no)}&limit=50`);
    assert.ok(byNo.some(i => i.invoice_id === all[0].invoice_id));
    assert.equal((await get('/api/invoices', 'q=Shop%20A')).length, all.length);
    assert.equal((await get('/api/invoices', 'q=100%25')).length, 0, 'a % in q is literal');
    await request(app).get('/api/invoices?limit=101').set(bearer(admin.accessToken)).expect(400);
  });

  test('orders: a page is whole orders with all their lines; filters', async () => {
    const all = await get('/api/orders', '');
    const [p1] = await get('/api/orders', 'limit=1');
    const [p2] = await get('/api/orders', 'limit=1&offset=1');
    assert.deepEqual([p1.order_id, p2.order_id], all.slice(0, 2).map(o => o.order_id));
    assert.deepEqual(p1.items, all[0].items);
    const delivered = await get('/api/orders', 'delivered=1');
    assert.ok(delivered.length && delivered.every(o => o.is_delivered === 1));
    assert.ok((await get('/api/orders', `q=${all[0].order_id}`)).some(o => o.order_id === all[0].order_id));
    assert.equal((await get('/api/orders', 'q=Tea')).length, all.length, 'by product name');
    assert.equal((await get('/api/orders', 'type=2')).length, 0, 'Shop A is a shop, not a distributor');
  });

  test("dashboard: today's orders by outlet type", async () => {
    const d = await get('/api/reports/dashboard', '');
    assert.equal(d.so_taken, d.orders, 'every outlet here is a shop (type 1)');
    assert.equal(d.so_taken_value, d.orders_value);
    assert.equal(d.asm_taken, 0);
    assert.ok(d.month_delivered_value >= d.so_delivered_value);
  });
});
