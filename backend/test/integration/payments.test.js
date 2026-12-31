// Payment taken with an order or at delivery (migration 035): a receipt that
// names the order, the order's paid amount, and credit with invoicing off.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close, getPool } = require('../../src/db');
const { fyOf } = require('../../src/lib/numbering');
const { nowIst } = require('../../src/lib/dates');

let id;
let admin;
let emp;
let seq = 0;
const today = () => nowIst().toISOString().slice(0, 10);
const yy = () => String(fyOf(today())).padStart(2, '0');
const q = sql => getPool().then(p => p.request().query(sql));

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

const order = localOrderId => request(app).post('/api/orders').set(bearer(emp.accessToken))
  .send({ shop_id: id.shopA, localOrderId, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 10, price: 100 }] });
// The SO collecting on their phone's receipt series.
const pay = (clientOrderId, tenders, shopId = id.shopA) => {
  seq += 1;
  return request(app).post('/api/receipts').set(bearer(emp.accessToken)).send({
    client_receipt_id: `pay-${seq}`, receipt_no: `R${id.empA}/${yy()}/${String(seq).padStart(4, '0')}`, receipt_date: today(),
    shop_id: shopId, client_order_id: clientOrderId, tenders,
  });
};
const mine = async localId => (await request(app).get('/api/orders/mine').set(bearer(emp.accessToken)).expect(200)).body
  .find(o => o.localOrderId === localId);
const balance = async () => (await request(app).get(`/api/shops/${id.shopA}/ledger`).set(bearer(admin.accessToken)).expect(200)).body.balance;

test('part payment with the order: a receipt names it and the order shows what is paid', async () => {
  // Paid at the counter before the order syncs: the link waits for it.
  await pay('ord-1', [{ mode: 'upi', amount: 300, reference: 'UTR1' }, { mode: 'card', amount: 200 }]).expect(201);
  await order('ord-1').expect(201);
  assert.equal((await mine('ord-1')).paid_amount, 500);

  await order('ord-2').expect(201);
  assert.equal((await mine('ord-2')).paid_amount, 0, 'credit: no receipt');

  const other = await pay('ord-2', [{ mode: 'cash', amount: 10 }], id.shopB);
  assert.equal(other.status, 404, 'another company\'s shop');
});

test('a receipt for an order of another shop is refused', async () => {
  const r = await q(`INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type)
    OUTPUT inserted.shop_id SELECT N'Shop A2', region_id, company_id, 0, 1 FROM dbo.shop_details WHERE shop_id = ${id.shopA}`);
  const res = await pay('ord-1', [{ mode: 'cash', amount: 10 }], r.recordset[0].shop_id);
  assert.equal(res.status, 400);
  assert.equal(res.body.code, 'ORDER_OTHER_SHOP');
});

test('invoicing off: a delivered order is owed, payments come off it; invoicing on: invoices only', async () => {
  assert.equal(await balance(), -500, 'paid before delivery: an advance');
  const o1 = (await mine('ord-1')).order_id;
  await request(app).post('/api/orders/deliver').set(bearer(emp.accessToken))
    .send([{ order_id: o1, delivered_on: `${today()} 10:00:00` }]).expect(200);
  assert.equal(await balance(), 500, '1000 delivered - 500 paid');
  const st = (await request(app).get(`/api/shops/${id.shopA}/ledger`).set(bearer(admin.accessToken))).body;
  assert.ok(st.rows.some(r => r.kind === 'order' && Number(r.debit) === 1000));
  const out = (await request(app).get('/api/outstanding').set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(out.find(s => s.shop_id === id.shopA).balance, 500);

  await q("UPDATE order_book.company SET invoicing_enabled = 1 WHERE company_id = 'C00001'");
  assert.equal(await balance(), -500, 'with invoicing on only invoices are owed');
  await q("UPDATE order_book.company SET invoicing_enabled = 0 WHERE company_id = 'C00001'");
});

test('an invoice lists the payments taken for its order', async () => {
  await q("UPDATE order_book.company SET invoicing_enabled = 1 WHERE company_id = 'C00001'");
  const o = (await order('ord-3').expect(201)).body;
  await pay('ord-3', [{ mode: 'cash', amount: 400 }]).expect(201);
  const inv = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o.order_id }).expect(201)).body;
  const got = (await request(app).get(`/api/invoices/${inv.invoice_id}`).set(bearer(admin.accessToken)).expect(200)).body;
  assert.equal(got.client_order_id, 'ord-3');
  assert.deepEqual(got.payments.map(p => [Number(p.total), p.tenders[0].mode]), [[400, 'cash']]);
  await q("UPDATE order_book.company SET invoicing_enabled = 0 WHERE company_id = 'C00001'");
});

test('the admin list by stage: to deliver, credit (not paid in full), completed (paid in full)', async () => {
  await pay('ord-4', [{ mode: 'cash', amount: 1000 }]).expect(201);
  const o4 = (await order('ord-4').expect(201)).body.order_id;
  await request(app).post('/api/orders/deliver').set(bearer(emp.accessToken))
    .send([{ order_id: o4, delivered_on: `${today()} 11:00:00` }]).expect(200);
  const o5 = (await order('ord-5').expect(201)).body.order_id;
  await request(app).post(`/api/orders/${o5}/cancel`).set(bearer(emp.accessToken)).send({ reason: 'shop closed' }).expect(200);

  const stage = async s => (await request(app).get('/api/orders').query({ stage: s, limit: 50 })
    .set(bearer(admin.accessToken)).expect(200)).body.map(o => o.localOrderId);
  const [open, credit, completed] = [await stage('open'), await stage('credit'), await stage('completed')];
  assert.ok(open.includes('ord-2') && open.includes('ord-3'), 'not delivered yet (ord-3 invoiced)');
  assert.ok(credit.includes('ord-1'), 'delivered, 500 of 1000 paid');
  assert.ok(completed.includes('ord-4'), 'delivered, paid in full');
  assert.ok(!open.includes('ord-1') && !open.includes('ord-4') && !credit.includes('ord-4') && !completed.includes('ord-1'));
  assert.ok(![...open, ...credit, ...completed].includes('ord-5'), 'cancelled: on no tab');
  assert.equal((await request(app).get('/api/orders').query({ stage: 'paid' }).set(bearer(admin.accessToken))).status, 400);
});
