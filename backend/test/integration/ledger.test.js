// Receipts, credit notes, the shop ledger and the credit-limit warning (FEATURE_PLAN.md Phase 4).
const { test, before, after } = require('node:test');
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
const q = sql => getPool().then(p => p.request().query(sql));

before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
  await q("UPDATE order_book.company SET invoicing_enabled = 1, van_sales_enabled = 1 WHERE company_id = 'C00001'");
  await q(`UPDATE dbo.shop_details SET opening_balance = 50, credit_limit = 500 WHERE shop_id = ${id.shopA}`);
});
after(close);

const balance = async () => (await request(app).get(`/api/shops/${id.shopA}/ledger`).set(bearer(admin.accessToken)).expect(200)).body.balance;
const invoiceOrder = async qty => {
  const order = (await request(app).post('/api/orders').set(bearer(emp.accessToken))
    .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: qty, price: 100 }] })
    .expect(201)).body;
  const inv = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: order.order_id }).expect(201)).body;
  return { order, invoiceId: inv.invoice_id };
};

test('balance, receipts (offline replay, cancel) and the credit-limit warning', async () => {
  assert.equal(Number(await balance()), 50, 'opening balance');
  const { invoiceId } = await invoiceOrder(3); // 300
  assert.equal(Number(await balance()), 350);

  // The SO collects at the shop with a number from the phone; the phone retries.
  const body = {
    client_receipt_id: 'rcpt-1', receipt_no: `R${id.empA}/${yy()}/0001`, receipt_date: today(), shop_id: id.shopA,
    tenders: [{ mode: 'cash', amount: 100 }, { mode: 'upi', amount: 50, reference: 'UTR123' }],
  };
  const first = await request(app).post('/api/receipts').set(bearer(emp.accessToken)).send(body).expect(201);
  const again = await request(app).post('/api/receipts').set(bearer(emp.accessToken)).send(body).expect(200);
  assert.equal(again.body.receipt_id, first.body.receipt_id, 'one receipt');
  await request(app).post('/api/receipts').set(bearer(emp.accessToken))
    .send({ ...body, client_receipt_id: 'rcpt-2' }).expect(409, /already used/);
  await request(app).post('/api/receipts').set(bearer(emp.accessToken))
    .send({ ...body, client_receipt_id: 'rcpt-3', receipt_no: `V${id.empA}/${yy()}/0002` }).expect(400);
  assert.equal(Number(await balance()), 200);

  // The office series, numbered by the server.
  const office = await request(app).post('/api/receipts').set(bearer(admin.accessToken))
    .send({ shop_id: id.shopA, tenders: [{ mode: 'cheque', amount: 20, reference: '000123', cheque_date: today() }] }).expect(201);
  const got = (await request(app).get(`/api/receipts/${office.body.receipt_id}`).set(bearer(admin.accessToken))).body;
  assert.equal(got.receipt_no, `RCPT/${yy()}/0001`);
  assert.equal(got.tenders[0].mode, 'cheque');
  assert.equal(Number(await balance()), 180);

  // A bounced cheque: cancelling brings the balance back; the SO may not cancel.
  await request(app).post(`/api/receipts/${office.body.receipt_id}/cancel`).set(bearer(emp.accessToken)).send({ reason: 'bounced' }).expect(403);
  await request(app).post(`/api/receipts/${office.body.receipt_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'bounced' }).expect(200);
  assert.equal(Number(await balance()), 200);

  // The statement runs from the opening balance.
  const st = (await request(app).get(`/api/shops/${id.shopA}/ledger`).set(bearer(admin.accessToken))).body;
  assert.deepEqual(st.rows.map(r => r.kind), ['invoice', 'receipt']);
  assert.equal(Number(st.rows.at(-1).balance), 200);

  // 200 owed + a 400 order > the 500 limit: warned, not blocked.
  const warned = await request(app).post('/api/orders').set(bearer(emp.accessToken))
    .send({ shop_id: id.shopA, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: 4, price: 100 }] }).expect(201);
  assert.deepEqual(warned.body.warnings, ['CREDIT_LIMIT']);

  // Outstanding: the shop with its balance, aged.
  const out = (await request(app).get('/api/outstanding').set(bearer(admin.accessToken)).expect(200)).body;
  const row = out.find(r => r.shop_id === id.shopA);
  assert.equal(Number(row.balance), 200);
  assert.equal(row.buckets.reduce((s, b) => s + Number(b), 0), 200);
  await request(app).get('/api/outstanding').set(bearer(emp.accessToken)).expect(403);
  assert.ok(invoiceId);

  // No advances: a payment on account never takes more than the 200 owed.
  const over = await request(app).post('/api/receipts').set(bearer(admin.accessToken))
    .send({ shop_id: id.shopA, tenders: [{ mode: 'cash', amount: 200.01 }] }).expect(400);
  assert.equal(over.body.code, 'RECEIPT_OVER_BALANCE');
  assert.equal(Number(await balance()), 200, 'nothing recorded');
});

test('returns: never more than invoiced; adjust lowers the balance, refund does not', async () => {
  const { invoiceId } = await invoiceOrder(2); // 200
  const inv = (await request(app).get(`/api/invoices/${invoiceId}`).set(bearer(admin.accessToken))).body;
  const item = inv.items[0];
  const before = Number(await balance());
  const line = qty => [{ invoice_item_id: item.invoice_item_id, quantity: qty, loose_qty: 0, restock: true }];

  await request(app).post('/api/credit-notes').set(bearer(admin.accessToken))
    .send({ invoice_id: invoiceId, reason: 'damaged', settle_mode: 'adjust', lines: line(3) }).expect(400, /left to return/);
  const cn = await request(app).post('/api/credit-notes').set(bearer(admin.accessToken))
    .send({ invoice_id: invoiceId, reason: 'damaged', settle_mode: 'adjust', lines: line(1) }).expect(201);
  assert.equal(Number(await balance()), before - 100);

  // The SO's phone series; one more than is left is refused.
  const soBody = {
    client_cn_id: 'cn-1', cn_no: `C${id.empA}/${yy()}/0001`, cn_date: today(), invoice_id: invoiceId,
    reason: 'unsold', settle_mode: 'refund', refund_mode: 'cash', lines: line(2),
  };
  await request(app).post('/api/credit-notes').set(bearer(emp.accessToken)).send(soBody).expect(400, /left to return/);
  const so = await request(app).post('/api/credit-notes').set(bearer(emp.accessToken)).send({ ...soBody, lines: line(1) }).expect(201);
  await request(app).post('/api/credit-notes').set(bearer(emp.accessToken)).send({ ...soBody, lines: line(1) }).expect(200);
  assert.equal(Number(await balance()), before - 100, 'a refund gave the money back');

  // The two returns add back to the invoice line exactly.
  const all = (await request(app).get(`/api/credit-notes?invoice_id=${invoiceId}`).set(bearer(admin.accessToken))).body;
  assert.equal(all.reduce((s, c) => s + Number(c.total), 0), Number(item.total_price));

  // Cancelling the adjusting note: the goods count as not returned, the balance comes back.
  await request(app).post(`/api/credit-notes/${cn.body.cn_id}/cancel`).set(bearer(admin.accessToken)).send({ reason: 'entered twice' }).expect(200);
  assert.equal(Number(await balance()), before);
  assert.ok(so.body.cn_id);

  // The public pages.
  const doc = (await request(app).get(`/api/credit-notes/${so.body.cn_id}`).set(bearer(emp.accessToken)).expect(200)).body;
  const page = await request(app).get(`/cn/${doc.receipt_token}`).expect(200);
  assert.match(page.text, /Credit Note/);
  const rc = (await request(app).get('/api/receipts').set(bearer(emp.accessToken))).body[0];
  assert.match((await request(app).get(`/r/${rc.receipt_token}?p=a5`).expect(200)).text, /Payment Receipt/);
});

test('a receipt: the balance before and after it, and the bills it settled, oldest first after earlier payments', async () => {
  const shop = (await q(`INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type)
    OUTPUT inserted.shop_id SELECT N'FIFO Shop', region_id, company_id, 0, type FROM dbo.shop_details WHERE shop_id = ${id.shopA}`))
    .recordset[0].shop_id;
  const bill = async qty => {
    const o = (await request(app).post('/api/orders').set(bearer(emp.accessToken))
      .send({ shop_id: shop, items: [{ product_id: id.productA, sub_item_id: id.subA, quantity: qty, price: 100 }] }).expect(201)).body;
    const inv = (await request(app).post('/api/invoices').set(bearer(admin.accessToken)).send({ order_id: o.order_id }).expect(201)).body;
    return (await request(app).get(`/api/invoices/${inv.invoice_id}`).set(bearer(admin.accessToken))).body.invoice_no;
  };
  const a = await bill(3); // 300
  const b = await bill(2); // 200
  const pay = async amount => (await request(app).post('/api/receipts').set(bearer(admin.accessToken))
    .send({ shop_id: shop, tenders: [{ mode: 'cash', amount }] }).expect(201)).body.receipt_id;
  const get = async rid => (await request(app).get(`/api/receipts/${rid}`).set(bearer(admin.accessToken)).expect(200)).body;

  const first = await get(await pay(100));
  assert.deepEqual([first.previous_balance, first.balance_after], [500, 400]);
  assert.deepEqual(first.settled, [{ no: a, date: today(), bill: 300, paid: 100, due: 200 }]);

  // The earlier 100 already paid the first bill in part: this one finishes it, then pays into the next.
  const second = await get(await pay(300));
  assert.deepEqual([second.previous_balance, second.balance_after], [400, 100]);
  assert.deepEqual(second.settled, [
    { no: a, date: today(), bill: 300, paid: 200, due: 0 },
    { no: b, date: today(), bill: 200, paid: 100, due: 100 },
  ]);

  const page = (await request(app).get(`/r/${second.receipt_token}`).expect(200)).text;
  assert.match(page, /Previous balance<\/span><span>Rs\.400\.00/);
  assert.match(page, /Paid \(Cash\)<\/span><span>- Rs\.300\.00/);
  assert.match(page, /Balance after<\/span><span>Rs\.100\.00/);
  assert.match(page, /Settled invoices/);
  for (const no of [a, b]) assert.ok(page.includes(`<td>${no}</td>`), `${no} in the settled table`);
});
