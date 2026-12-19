// Regression tests for the security review findings (docs/security-review-2026-12.md).
// One describe block per finding, named after it.
const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { close } = require('../../src/db');

let id;
before(async () => {
  await reset();
  id = await ids();
});
after(close);

describe('SR-1 account takeover via /login/Createlogin', () => {
  test('the legacy endpoint is gone', async () => {
    await request(app).post('/login/Createlogin').send({ mobile: MOBILES.adminA }).expect(404);
  });
  test('tokens are only issued after a correct OTP', async () => {
    await request(app).post('/api/auth/otp/send').send({ mobile_no: MOBILES.adminA }).expect(200);
    const bad = await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.adminA, otp: '000000' });
    assert.equal(bad.status, 400);
    assert.equal(bad.body.accessToken, undefined);
  });
});

describe('SR-2 OTP disclosed in the send-otp response', () => {
  test('the response never contains the code', async () => {
    const res = await request(app).post('/api/auth/otp/send').send({ mobile_no: '9876543210' }).expect(200);
    assert.deepEqual(Object.keys(res.body).sort(), ['message', 'status']);
  });
});

describe('SR-3 unlimited OTP guessing', () => {
  test('5 wrong codes lock the number with 423 + Retry-After', async () => {
    const mobile = '9876500001';
    await request(app).post('/api/auth/otp/send').send({ mobile_no: mobile }).expect(200);
    let res;
    for (let i = 0; i < 5; i++) res = await request(app).post('/api/auth/otp/verify').send({ mobile_no: mobile, otp: '000000' });
    assert.equal(res.status, 423);
    assert.ok(Number(res.headers['retry-after']) > 0);
    const after = await request(app).post('/api/auth/otp/send').send({ mobile_no: mobile });
    assert.equal(after.status, 423, 'locked numbers cannot request new codes either');
  });
});

describe('SR-4 app token reaches superadmin APIs', () => {
  test('an app access token is rejected', async () => {
    const { accessToken } = await login(MOBILES.adminA);
    await request(app).get('/api/superadmin/companies').set(bearer(accessToken)).expect(401);
    await request(app).get('/api/superadmin/companies').set('Cookie', `sa_token=${accessToken}`).expect(401);
  });
  test('a superadmin cookie is not an app token', async () => {
    const res = await request(app).post('/api/superadmin/login').send({ username: 'superadmin', password: 'test-password' }).expect(200);
    const cookie = res.headers['set-cookie'][0];
    await request(app).get('/api/superadmin/companies').set('Cookie', cookie).expect(200);
    const token = /sa_token=([^;]+)/.exec(cookie)[1];
    await request(app).get('/api/orders').set(bearer(token)).expect(401);
  });
  test('wrong superadmin password -> 401', async () => {
    await request(app).post('/api/superadmin/login').send({ username: 'superadmin', password: 'nope' }).expect(401);
  });
});

describe('SR-5 unauthenticated data access', () => {
  for (const path of ['/api/employees', '/api/orders', '/api/attendance/report', '/api/files/id_proofs/C00001/x.jpg', '/api/auth/me']) {
    test(`GET ${path} needs a token`, async () => {
      await request(app).get(path).expect(401);
    });
  }
});

describe('SR-6 cross-tenant access (company id from the URL)', () => {
  test("admin of A cannot read B's employee", async () => {
    const { accessToken } = await login(MOBILES.adminA);
    await request(app).get(`/api/employees/${id.empB}`).set(bearer(accessToken)).expect(404);
    await request(app).get(`/api/employees/${id.empB}/visits`).set(bearer(accessToken)).expect(404);
  });
  test("admin of A cannot delete B's shop", async () => {
    const { accessToken } = await login(MOBILES.adminA);
    await request(app).delete(`/api/shops/${id.shopB}`).set(bearer(accessToken)).expect(404);
  });
  test("employee of A cannot order at B's shop or with B's product", async () => {
    const { accessToken } = await login(MOBILES.empA);
    const item = { product_id: id.productA, quantity: 1, price: 10 };
    await request(app).post('/api/orders').set(bearer(accessToken)).send({ shop_id: id.shopB, items: [item] }).expect(404);
    await request(app).post('/api/orders').set(bearer(accessToken))
      .send({ shop_id: id.shopA, items: [{ ...item, product_id: id.productB }] }).expect(404);
  });
  test('lists only contain the caller company', async () => {
    const { accessToken } = await login(MOBILES.adminA);
    const res = await request(app).get('/api/employees').set(bearer(accessToken)).expect(200);
    assert.ok(res.body.length > 0);
    assert.ok(res.body.every(e => e.company_id === 'C00001'));
  });
  test('an employee cannot read another employee, nor admin routes', async () => {
    const { accessToken } = await login(MOBILES.empA);
    await request(app).get(`/api/employees/${id.empB}`).set(bearer(accessToken)).expect(403);
    await request(app).get('/api/employees').set(bearer(accessToken)).expect(403);
    await request(app).delete(`/api/shops/${id.shopA}`).set(bearer(accessToken)).expect(403);
  });
});

describe('SR-7 path traversal in file download', () => {
  test('encoded ../ is rejected', async () => {
    const { accessToken } = await login(MOBILES.adminA);
    await request(app).get('/api/files/id_proofs/C00001/..%2f..%2fapp.js').set(bearer(accessToken)).expect(400);
    const dotdot = await request(app).get('/api/files/../../app.js').set(bearer(accessToken));
    assert.ok([400, 404].includes(dotdot.status));
    await request(app).get('/api/files/secrets/C00001/00000000-0000-0000-0000-000000000000.jpg').set(bearer(accessToken)).expect(400);
  });
  test("another company's file looks missing", async () => {
    const { accessToken } = await login(MOBILES.adminA);
    await request(app).get('/api/files/shop_images/C00002/00000000-0000-0000-0000-000000000000.jpg').set(bearer(accessToken)).expect(404);
  });
});

describe('SR-8 uploads accept any content', () => {
  test('a non-image named .jpg is rejected; a real PNG is stored and served', async () => {
    const { accessToken } = await login(MOBILES.empA);
    await request(app).post(`/api/shops/${id.shopA}/image`).set(bearer(accessToken))
      .attach('image', Buffer.from('<?php echo 1; ?>'), { filename: 'x.jpg', contentType: 'image/jpeg' }).expect(400);
    const png = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fea7d6a4a50000000049454e44ae426082', 'hex');
    const res = await request(app).post(`/api/shops/${id.shopA}/image`).set(bearer(accessToken))
      .attach('image', png, { filename: 'photo.png', contentType: 'image/png' }).expect(201);
    const path = new URL(res.body.image_url).pathname;
    const file = await request(app).get(path).set(bearer(accessToken)).expect(200);
    assert.equal(file.headers['content-type'], 'image/png');
  });
});

describe('SR-9 refresh tokens stored and reusable', () => {
  test('rotation invalidates the old token; logout revokes the session', async () => {
    const session = await login(MOBILES.adminA);
    const r1 = await request(app).post('/api/auth/refresh').send({ refreshToken: session.refreshToken }).expect(200);
    assert.ok(r1.body.accessToken && r1.body.refreshToken !== session.refreshToken);
    await request(app).post('/api/auth/refresh').send({ refreshToken: session.refreshToken }).expect(401);
    await request(app).post('/api/auth/logout').send({ refreshToken: r1.body.refreshToken }).expect(200);
    await request(app).post('/api/auth/refresh').send({ refreshToken: r1.body.refreshToken }).expect(401);
  });
  test('only a hash is stored', async () => {
    const session = await login(MOBILES.adminA);
    const pool = await require('../../src/db').getPool();
    const r = await pool.request().input('t', session.refreshToken).query('SELECT COUNT(*) AS n FROM dbo.refresh_tokens WHERE token_hash = @t');
    assert.equal(r.recordset[0].n, 0);
  });
});

describe('SR-10 disabled users keep working until token expiry', () => {
  test('deactivating an employee ends their session immediately', async () => {
    const admin = await login(MOBILES.adminA);
    const emp = await login(MOBILES.empA);
    await request(app).get('/api/attendance/today').set(bearer(emp.accessToken)).expect(200);
    await request(app).post(`/api/employees/${id.empA}/toggle-active`).set(bearer(admin.accessToken)).expect(200);
    await request(app).get('/api/attendance/today').set(bearer(emp.accessToken)).expect(401);
    await request(app).post('/api/auth/refresh').send({ refreshToken: emp.refreshToken }).expect(401);
    await request(app).post(`/api/employees/${id.empA}/toggle-active`).set(bearer(admin.accessToken)).expect(200);
  });
});

describe('SR-11 sign-up without phone verification', () => {
  test('register needs a signup token from a verified OTP; company starts pending', async () => {
    const company = { admin_name: 'New Owner', company_name: 'Gamma Ltd' };
    await request(app).post('/api/auth/register').send(company).expect(401);
    const verified = await login(MOBILES.newUser);
    assert.equal(verified.registered, false);
    const reg = await request(app).post('/api/auth/register').set(bearer(verified.signupToken)).send(company).expect(201);
    assert.match(reg.body.company_id, /^C\d{5}$/);
    // Pending until the superadmin verifies it.
    await request(app).post('/api/auth/otp/send').send({ mobile_no: MOBILES.newUser }).expect(200);
    const pending = await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.newUser, otp: '123456' });
    assert.equal(pending.status, 403);
    assert.equal(pending.body.code, 'COMPANY_PENDING');
    const sa = await request(app).post('/api/superadmin/login').send({ username: 'superadmin', password: 'test-password' });
    await request(app).post(`/api/superadmin/companies/${reg.body.company_id}/verify`).set('Cookie', sa.headers['set-cookie'][0]).expect(200);
    const ok = await login(MOBILES.newUser);
    assert.equal(ok.roleId, 1);
  });
  test('a signup token is not an access token', async () => {
    const verified = await login('9000000009');
    assert.ok(verified.accessToken || verified.signupToken);
    if (verified.signupToken) await request(app).get('/api/auth/me').set(bearer(verified.signupToken)).expect(401);
  });
});

describe('SR-12 internal errors leaked to clients', () => {
  test('malformed JSON and unknown API paths get clean JSON errors', async () => {
    const res = await request(app).post('/api/auth/otp/send').set('Content-Type', 'application/json').send('{bad').expect(400);
    assert.deepEqual(res.body, { error: 'Malformed JSON body' });
    await request(app).get('/api/nope').expect(401);
  });
});
