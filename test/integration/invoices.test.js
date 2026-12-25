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
});
