// Company settings and shop billing fields (FEATURE_PLAN.md Phase 0).
const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close } = require('../../src/db');

const GSTIN = '27AAPFU0939F1ZV'; // valid checksum, Maharashtra

let id;
let admin;
let emp;
before(async () => {
  await reset();
  id = await ids();
  admin = await login(MOBILES.adminA);
  emp = await login(MOBILES.empA);
});
after(close);

describe('settings', () => {
  test('everyone reads them; every switch starts off except staff price edits', async () => {
    const s = await request(app).get('/api/settings').set(bearer(emp.accessToken)).expect(200);
    assert.equal(s.body.gst_enabled, false);
    assert.equal(s.body.invoicing_enabled, false);
    assert.equal(s.body.staff_can_edit_price, true);
    assert.equal(s.body.invoice_prefix, 'INV');
    assert.equal(s.body.print_settings.default_paper, 'a4');
  });

  test('the dependency rules', async () => {
    const put = body => request(app).put('/api/settings').set(bearer(admin.accessToken)).send(body);
    assert.equal((await put({ gst_enabled: true }).expect(400)).body.code, 'GST_NEEDS_GSTIN');
    assert.equal((await put({ gstin_no: '27AAPFU0939F1ZX' }).expect(400)).body.code, 'GSTIN_INVALID');
    assert.equal((await put({ van_sales_enabled: true }).expect(400)).body.code, 'VAN_NEEDS_INVOICING');
    assert.equal((await put({ batch_tracking_enabled: true }).expect(400)).body.code, 'BATCHES_NEED_INVENTORY');
    await put({ print_settings: { show_upi_qr: true } }).expect(400);

    const ok = await put({ gstin_no: GSTIN.toLowerCase(), gst_enabled: true, invoicing_enabled: true, van_sales_enabled: true,
      invoice_prefix: 'ab1', print_settings: { default_paper: 'a5' } }).expect(200);
    assert.equal(ok.body.gstin_no, GSTIN);
    assert.equal(ok.body.state_code, '27', 'state comes from the GSTIN');
    assert.equal(ok.body.invoice_prefix, 'AB1');
    assert.equal(ok.body.print_settings.default_paper, 'a5');
    await put({ gstin_no: '' }).expect(400); // GST is on
    await put({ gst_enabled: true, invoice_prefix: 'TOOLONG1' }).expect(400);
  });

  test('only admins change them, and only the owner', async () => {
    await request(app).put('/api/settings').set(bearer(emp.accessToken)).send({ round_off_enabled: true }).expect(403);
    await request(app).post('/api/admins').set(bearer(admin.accessToken))
      .send({ admin_name: 'Manager', mobile_no: '9222222223' }).expect(201);
    const manager = await login('9222222223');
    await request(app).put('/api/settings').set(bearer(manager.accessToken)).send({ round_off_enabled: true }).expect(403);
  });
});

describe('shop billing fields', () => {
  test('a GSTIN sets the state; the admin edits credit limit and opening balance', async () => {
    const created = await request(app).post('/api/shops').set(bearer(emp.accessToken))
      .field('shop_name', 'GST Shop').field('type', '1').field('gstin', GSTIN).field('pincode', '416516')
      .field('credit_limit', '5000').expect(201); // an employee's credit limit is ignored
    const shopId = created.body.shop_id;
    let shop = (await request(app).get('/api/shops').set(bearer(admin.accessToken))).body.find(s => s.shop_id === shopId);
    assert.equal(shop.state_code, '27');
    assert.equal(shop.pincode, '416516');
    assert.equal(shop.credit_limit, null);

    await request(app).post('/api/shops').set(bearer(emp.accessToken))
      .field('shop_name', 'Bad').field('type', '1').field('gstin', '27AAPFU0939F1ZX').expect(400);

    // Field staff edit the details (field.test.js); the credit limit stays the admin's.
    await request(app).put(`/api/shops/${shopId}`).set(bearer(emp.accessToken)).send({ shop_name: 'X', credit_limit: 9999 }).expect(200);
    shop = (await request(app).get('/api/shops').set(bearer(admin.accessToken))).body.find(s => s.shop_id === shopId);
    assert.equal(shop.credit_limit, null);
    await request(app).put(`/api/shops/${shopId}`).set(bearer(admin.accessToken))
      .send({ shop_name: 'GST Shop', gstin: '', credit_limit: 25000, opening_balance: 1200.5, opening_balance_date: '2026-04-01' })
      .expect(200);
    shop = (await request(app).get('/api/shops').set(bearer(admin.accessToken))).body.find(s => s.shop_id === shopId);
    assert.equal(shop.gstin, null);
    assert.equal(shop.state_code, null);
    assert.equal(Number(shop.credit_limit), 25000);
    assert.equal(Number(shop.opening_balance), 1200.5);
    await request(app).put(`/api/shops/${id.shopB}`).set(bearer(admin.accessToken)).send({ shop_name: 'Theirs' }).expect(404);
  });
});
