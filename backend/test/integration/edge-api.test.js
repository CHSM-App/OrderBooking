// Edge cases from TEST_PROMPT.md §1-3, §5, §6: auth, sessions, the
// subscription gate, tenancy, roles, superadmin panel and API hardening.
// Only what auth/flows/security.test.js do not already cover. A test marked
// { todo: 'BUG-nn' } documents a known failure from docs/test-report-2026-12-21.md:
// it runs, but does not fail the suite until the bug is fixed.
const { describe, test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');
const { app, request, reset, ids, login, bearer, MOBILES } = require('./helpers');
const { getPool, close } = require('../../src/db');
const config = require('../../src/config');
const tokens = require('../../src/lib/tokens');
const { forgetAll } = require('../../src/middleware/auth');
const regionsService = require('../../src/services/regions');

const q = async (text, inputs = {}) => {
  const r = (await getPool()).request();
  for (const [k, v] of Object.entries(inputs)) r.input(k, v);
  return (await r.query(text)).recordset;
};
// Access tokens minted directly: the account state is still checked live.
const tokenFor = (kind, id, company_id, role_id) => bearer(tokens.signAccess({ kind, id, role_id, company_id }));
// A distinct client IP per rate-limit test (TRUST_PROXY = 1 honours one XFF hop).
const fromIp = ip => ({ 'X-Forwarded-For': ip });
const PNG = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8ffff3f0005fe02fea7d6a4a50000000049454e44ae426082', 'hex');

// Rate limits are off in tests unless TEST_RATE_LIMITS is set (limits.js).
async function withRateLimits(fn) {
  process.env.TEST_RATE_LIMITS = '1';
  try { await fn(); } finally { delete process.env.TEST_RATE_LIMITS; }
}

let id;
let A; // company A actors: { owner, manager, so, so2, asm } -> auth headers
let B;
before(async () => {
  await reset();
  id = await ids();
  await q(`
    DECLARE @rA INT = (SELECT region_id FROM dbo.region WHERE company_id = 'C00001');
    INSERT INTO dbo.admin_login (admin_name, mobile_no, role_id, company_id, active_status, is_superadmin) VALUES
      (N'Bina Owner', '9000000004', 1, 'C00002', 0, 1), (N'Manu Manager', '9000000005', 1, 'C00001', 0, 0);
    INSERT INTO dbo.employee_login (emp_name, emp_mobile, role_id, region_id, company_id, active_status, joining_date) VALUES
      (N'Sonu SO', '9000000006', 2, @rA, 'C00001', 0, '2026-01-01'), (N'Anu ASM', '9000000007', 3, @rA, 'C00001', 0, '2026-01-01');
    INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type) VALUES
      (N'Depot A', @rA, 'C00001', 0, 2), (N'Legacy A', @rA, 'C00001', 0, NULL);`);
  const one = async sqlText => (await q(sqlText))[0].id;
  id.ownerA = await one(`SELECT admin_id AS id FROM dbo.admin_login WHERE mobile_no = '${MOBILES.adminA}'`);
  id.ownerB = await one("SELECT admin_id AS id FROM dbo.admin_login WHERE mobile_no = '9000000004'");
  id.managerA = await one("SELECT admin_id AS id FROM dbo.admin_login WHERE mobile_no = '9000000005'");
  id.so2 = await one("SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '9000000006'");
  id.asmA = await one("SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '9000000007'");
  id.depotA = await one("SELECT shop_id AS id FROM dbo.shop_details WHERE shop_name = N'Depot A'");
  id.legacyA = await one("SELECT shop_id AS id FROM dbo.shop_details WHERE shop_name = N'Legacy A'");
  id.regionA = await one("SELECT region_id AS id FROM dbo.region WHERE company_id = 'C00001'");
  id.regionB = await one("SELECT region_id AS id FROM dbo.region WHERE company_id = 'C00002'");
  id.subB = await one("SELECT ps.sub_item_id AS id FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id WHERE p.company_id = 'C00002'");
  A = {
    owner: tokenFor('admin', id.ownerA, 'C00001', 1),
    manager: tokenFor('admin', id.managerA, 'C00001', 1),
    so: tokenFor('employee', id.empA, 'C00001', 2),
    so2: tokenFor('employee', id.so2, 'C00001', 2),
    asm: tokenFor('employee', id.asmA, 'C00001', 3),
  };
  B = { owner: tokenFor('admin', id.ownerB, 'C00002', 1), so: tokenFor('employee', id.empB, 'C00002', 2) };
  // One order in B, for cross-tenant delivery checks.
  const o = await request(app).post('/api/orders').set(B.so)
    .send({ shop_id: id.shopB, items: [{ product_id: id.productB, quantity: 1, price: 5 }] }).expect(201);
  id.orderB = o.body.order_id;
});
after(close);

describe('§1 setup: request ids, health, error bodies', () => {
  test('1.8 every response carries X-Request-Id; a safe incoming id is echoed, an unsafe one replaced', async () => {
    for (const res of [
      await request(app).get('/api/health'),
      await request(app).get('/api/nope'),
      await request(app).post('/api/auth/otp/send').send({ mobile_no: 'x' }),
      await request(app).get('/api/regions'),
    ]) assert.match(res.headers['x-request-id'], /^[\w-]{1,64}$/);
    const echoed = await request(app).get('/api/health').set('X-Request-Id', 'abc-123');
    assert.equal(echoed.headers['x-request-id'], 'abc-123');
    const replaced = await request(app).get('/api/health').set('X-Request-Id', 'bad id <x>');
    assert.notEqual(replaced.headers['x-request-id'], 'bad id <x>');
  });

  test('1.6 health has its own limit: the 61st call in a minute -> 429', () => withRateLimits(async () => {
    for (let i = 0; i < 60; i++) await request(app).get('/api/health').set(fromIp('10.1.6.1')).expect(200);
    const res = await request(app).get('/api/health').set(fromIp('10.1.6.1')).expect(429);
    assert.equal(res.body.code, 'RATE_LIMITED');
    await request(app).get('/api/health').set(fromIp('10.1.6.2')).expect(200);
  }));

  test('1.9 an unexpected error (SQL text in the message) -> generic 500, no SQL, no stack', async () => {
    const m = mock.method(regionsService, 'list', async () => {
      throw new Error("Invalid column name 'secret_col'. SELECT * FROM dbo.region WHERE company_id = 'C00001'\n    at D:\\app\\src\\x.js:1:1");
    });
    try {
      const res = await request(app).get('/api/regions').set(A.owner).expect(500);
      assert.deepEqual(res.body, { error: 'Something went wrong. Please try again.' });
    } finally { m.mock.restore(); }
  });
});

describe('§2.1 OTP send', () => {
  test('every accepted format is one number: they share the 3-per-10-minutes budget', async () => {
    const formats = ['9876500011', '+919876500011', '+91 98765 00011', '09876500011', '91-9876500011'];
    for (const f of formats.slice(0, 3)) await request(app).post('/api/auth/otp/send').send({ mobile_no: f }).expect(200);
    for (const f of formats.slice(3)) {
      const res = await request(app).post('/api/auth/otp/send').send({ mobile_no: f });
      assert.equal(res.status, 429, f);
    }
    const rows = await q("SELECT DISTINCT mobile_no FROM order_book.otp_verification WHERE mobile_no LIKE '%9876500011'");
    assert.deepEqual(rows.map(r => r.mobile_no), ['9876500011']);
  });

  for (const [label, body] of [
    ['null', { mobile_no: null }], ['emoji', { mobile_no: '98765😀4321' }], ['10 KB string', { mobile_no: '9'.repeat(10240) }],
    ['SQL', { mobile_no: "' OR 1=1--" }], ['object', { mobile_no: { $gt: '' } }], ['empty body', {}],
  ]) {
    test(`invalid input -> 400: ${label}`, async () => {
      const res = await request(app).post('/api/auth/otp/send').send(body);
      assert.equal(res.status, 400);
    });
  }

  test('no body at all (no Content-Type) -> 400, not 500', { todo: 'BUG-05' }, async () => {
    const res = await request(app).post('/api/auth/otp/send');
    assert.equal(res.status, 400);
  });

  test('the 4th send within 10 minutes -> 429 with Retry-After', { todo: 'BUG-17' }, async () => {
    for (let i = 0; i < 3; i++) await request(app).post('/api/auth/otp/send').send({ mobile_no: '9876500012' }).expect(200);
    const res = await request(app).post('/api/auth/otp/send').send({ mobile_no: '9876500012' }).expect(429);
    assert.ok(res.headers['retry-after'], 'Retry-After header');
  });

  test('the 9th send for one number in a day -> 429 (per-phone limiter)', () => withRateLimits(async () => {
    for (let i = 0; i < 8; i++) {
      await q("DELETE FROM order_book.otp_verification WHERE mobile_no = '9876500013'"); // stay under the 10-minute cap
      await request(app).post('/api/auth/otp/send').set(fromIp(`10.2.1.${i}`)).send({ mobile_no: '+91 9876500013' }).expect(200);
    }
    const res = await request(app).post('/api/auth/otp/send').set(fromIp('10.2.1.99')).send({ mobile_no: '09876500013' }).expect(429);
    assert.match(res.body.error, /today/);
    assert.ok(res.headers['retry-after']);
  }));

  test('the 11th send from one IP in 15 minutes (different numbers) -> 429', () => withRateLimits(async () => {
    for (let i = 0; i < 10; i++) {
      await request(app).post('/api/auth/otp/send').set(fromIp('10.2.2.1')).send({ mobile_no: `98765001${20 + i}` }).expect(200);
    }
    await request(app).post('/api/auth/otp/send').set(fromIp('10.2.2.1')).send({ mobile_no: '9876500199' }).expect(429);
  }));

  test('while a number is locked, sending -> 423 with Retry-After', async () => {
    await q("INSERT INTO order_book.auth_lockouts (mobile_no, failed_count, lock_count, locked_until) VALUES ('9876500014', 5, 1, DATEADD(MINUTE, 10, SYSUTCDATETIME()))");
    const res = await request(app).post('/api/auth/otp/send').send({ mobile_no: '9876500014' }).expect(423);
    assert.ok(Number(res.headers['retry-after']) > 500);
  });
});

describe('§2.2 OTP verify', () => {
  const wrong = mobile => request(app).post('/api/auth/otp/verify').send({ mobile_no: mobile, otp: '000000' });

  test('lockouts escalate 15 -> 30 -> 60 min, cap at 24 h, and each lock is audit-logged', async () => {
    const m = '9876500021';
    const lockMinutes = async () => {
      const [r] = await q('SELECT DATEDIFF(SECOND, SYSUTCDATETIME(), locked_until) AS s FROM order_book.auth_lockouts WHERE mobile_no = @m', { m });
      return Math.round(r.s / 60);
    };
    const expire = () => q('UPDATE order_book.auth_lockouts SET locked_until = DATEADD(SECOND, -1, SYSUTCDATETIME()) WHERE mobile_no = @m', { m });
    for (const expected of [15, 30, 60]) {
      for (let i = 0; i < 4; i++) assert.equal((await wrong(m)).status, 400);
      assert.equal((await wrong(m)).status, 423);
      assert.equal(await lockMinutes(), expected);
      await expire();
    }
    await q('UPDATE order_book.auth_lockouts SET lock_count = 20 WHERE mobile_no = @m', { m });
    for (let i = 0; i < 5; i++) await wrong(m);
    assert.equal(await lockMinutes(), 24 * 60);
    const audits = await q("SELECT COUNT(*) AS n FROM dbo.audit_logs WHERE event_type = 'auth.locked' AND label LIKE '%0021'");
    assert.equal(audits[0].n, 4);
  });

  test('a demo number with a wrong code counts towards lockout; a non-demo number cannot use DEMO_OTP', async () => {
    for (let i = 0; i < 5; i++) await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.newUser, otp: '654321' });
    await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.newUser, otp: '123456' }).expect(423);
    await q("DELETE FROM order_book.auth_lockouts WHERE mobile_no = @m", { m: MOBILES.newUser });

    await request(app).post('/api/auth/otp/send').send({ mobile_no: '9876500022' }).expect(200);
    const res = await request(app).post('/api/auth/otp/verify').send({ mobile_no: '9876500022', otp: config.demo.otp }).expect(400);
    assert.equal(res.body.code, 'OTP_INVALID');
  });

  test('the code may be sent as a JSON number; padded or short codes are rejected', async () => {
    await request(app).post('/api/auth/otp/send').send({ mobile_no: MOBILES.empA }).expect(200);
    for (const otp of [' 123456 ', '12345', '1234567', null]) {
      await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.empA, otp }).expect(400);
    }
    const ok = await request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.empA, otp: 123456 }).expect(200);
    assert.equal(ok.body.registered, true);
  });

  test('two verifies with the same correct code at once create one session', { todo: 'BUG-14' }, async () => {
    await request(app).post('/api/auth/otp/send').send({ mobile_no: MOBILES.empA }).expect(200);
    const before = (await q("SELECT COUNT(*) AS n FROM dbo.refresh_tokens WHERE user_kind = 'employee' AND user_id = @id", { id: id.empA }))[0].n;
    const results = await Promise.all([1, 2, 3].map(() =>
      request(app).post('/api/auth/otp/verify').send({ mobile_no: MOBILES.empA, otp: '123456' })));
    const after = (await q("SELECT COUNT(*) AS n FROM dbo.refresh_tokens WHERE user_kind = 'employee' AND user_id = @id", { id: id.empA }))[0].n;
    assert.equal(results.filter(r => r.status === 200).length, 1);
    assert.equal(after - before, 1);
  });
});

describe('§2.3 register', () => {
  const signup = mobile => tokens.signTyped('signup', { mobile }, '15m');
  const register = (token, body) => request(app).post('/api/auth/register').set(bearer(token)).send(body);

  test('rejected tokens: refresh token, alg none, tampered payload', async () => {
    const s = await login(MOBILES.adminA);
    const good = signup('9876500031');
    const [h, p, sig] = good.split('.');
    const tampered = `${h}.${Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(p, 'base64url')), mobile: '9876500032' })).toString('base64url')}.${sig}`;
    const none = `${Buffer.from('{"alg":"none","typ":"JWT"}').toString('base64url')}.${Buffer.from(JSON.stringify({ mobile: '9876500031', typ: 'signup' })).toString('base64url')}.`;
    for (const t of [s.refreshToken, none, tampered]) {
      const res = await register(t, { admin_name: 'X', company_name: 'Y' });
      assert.equal(res.status, 401);
      assert.equal(res.body.code, 'SIGNUP_TOKEN_INVALID');
    }
  });

  test('reusing a signup token creates no second company; two sign-ups without email are fine', async () => {
    const t = signup('9876500033');
    await register(t, { admin_name: 'One', company_name: 'One Co' }).expect(201);
    const companies = (await q('SELECT COUNT(*) AS n FROM order_book.company'))[0].n;
    await register(t, { admin_name: 'One', company_name: 'One Co again' }).expect(409);
    assert.equal((await q('SELECT COUNT(*) AS n FROM order_book.company'))[0].n, companies);
    await register(signup('9876500034'), { admin_name: 'Two', company_name: 'Two Co', email: '' }).expect(201);
  });

  test('Devanagari and HTML are stored as plain text', async () => {
    const res = await register(signup('9876500035'), { admin_name: 'सागर देसाई', company_name: '<img src=x onerror=alert(1)>' }).expect(201);
    assert.equal(res.body.user.name, 'सागर देसाई');
    assert.equal(res.body.user.company_name, '<img src=x onerror=alert(1)>');
  });

  test('a company name longer than the column -> 400', async () => {
    await register(signup('9876500036'), { admin_name: 'A', company_name: 'x'.repeat(101) }).expect(400);
  });

  test('duplicate admin email -> 409 with code DUPLICATE (as the admins API and the spec use)', { todo: 'BUG-24' }, async () => {
    await register(signup('9876500037'), { admin_name: 'E1', company_name: 'E1', email: 'dup@example.com' }).expect(201);
    const res = await register(signup('9876500038'), { admin_name: 'E2', company_name: 'E2', email: 'dup@example.com' }).expect(409);
    assert.equal(res.body.code, 'DUPLICATE');
  });

  test('the 6th sign-up from one IP within an hour -> 429', () => withRateLimits(async () => {
    for (let i = 0; i < 5; i++) {
      await register(signup(`98765004${10 + i}`), { admin_name: 'R', company_name: `Rate ${i}` }).set(fromIp('10.2.3.1')).expect(201);
    }
    await register(signup('9876500499'), { admin_name: 'R', company_name: 'Rate 6' }).set(fromIp('10.2.3.1')).expect(429);
  }));

  test('a legacy company id that is not C + digits does not break every sign-up', { todo: 'BUG-23' }, async () => {
    await q("INSERT INTO order_book.company (company_id, company_name, is_verified) VALUES ('CLEGACY', N'Old', 0)");
    try {
      await register(signup('9876500039'), { admin_name: 'L', company_name: 'After legacy' }).expect(201);
    } finally {
      await q("DELETE FROM order_book.company WHERE company_id = 'CLEGACY'");
    }
  });
});

describe('§2.4 sessions', () => {
  test('an expired access token, and one issued before sessions_valid_after -> 401', async () => {
    const expired = jwt.sign({ kind: 'admin', uid: id.ownerA, role_id: 1, company_id: 'C00001', iat: Math.floor(Date.now() / 1000) - 7200, exp: Math.floor(Date.now() / 1000) - 3600 }, config.jwtSecret);
    await request(app).get('/api/auth/me').set(bearer(expired)).expect(401);
    const old = jwt.sign({ kind: 'employee', uid: id.asmA, role_id: 3, company_id: 'C00001', iat: Math.floor(Date.now() / 1000) - 120 }, config.jwtSecret, { expiresIn: '1h' });
    await request(app).get('/api/auth/me').set(bearer(old)).expect(200);
    await q('UPDATE dbo.employee_login SET sessions_valid_after = DATEADD(SECOND, -60, SYSUTCDATETIME()) WHERE emp_id = @id', { id: id.asmA });
    forgetAll();
    await request(app).get('/api/auth/me').set(bearer(old)).expect(401);
    await q('UPDATE dbo.employee_login SET sessions_valid_after = NULL WHERE emp_id = @id', { id: id.asmA });
    forgetAll();
  });

  test('header variants never authenticate wrongly', async () => {
    const t = tokens.signAccess({ kind: 'admin', id: id.ownerA, role_id: 1, company_id: 'C00001' });
    await request(app).get('/api/auth/me').set('Authorization', `bearer ${t}`).expect(200);
    await request(app).get('/api/auth/me').set('Authorization', `Bearer  ${t}`).expect(200);
    for (const h of ['Bearer', 'Bearer ', `Basic ${t}`, `Token ${t}`, `Bearer ${t} extra`]) {
      await request(app).get('/api/auth/me').set('Authorization', h).expect(401);
    }
    await request(app).get(`/api/auth/me?token=${t}`).expect(401);
    await request(app).get(`/api/auth/me?access_token=${t}`).expect(401);
  });

  test('/me carries is_verified for display', async () => {
    const res = await request(app).get('/api/auth/me').set(A.owner).expect(200);
    assert.ok('is_verified' in res.body);
  });

  test('two refreshes with the same token within 30 s both succeed (TEST_PROMPT 2.4)', { todo: 'BUG-22' }, async () => {
    const s = await login(MOBILES.adminA);
    await request(app).post('/api/auth/refresh').send({ refreshToken: s.refreshToken }).expect(200);
    await request(app).post('/api/auth/refresh').send({ refreshToken: s.refreshToken }).expect(200);
  });

  test('admin changes an employee mobile or role -> that employee is signed out at once', async () => {
    const emp = await request(app).post('/api/employees').set(A.owner)
      .send({ emp_name: 'Mobile Change', emp_mobile: '9876500041', role_id: 2, region_id: id.regionA }).expect(201);
    // Tokens are minted a second after any session reset: iat is whole seconds.
    const fresh = async role => {
      await new Promise(r => setTimeout(r, 1100));
      return tokenFor('employee', emp.body.emp_id, 'C00001', role);
    };
    const t = await fresh(2);
    await request(app).get('/api/employees/me').set(t).expect(200);
    await request(app).put(`/api/employees/${emp.body.emp_id}`).set(A.owner).send({ emp_mobile: '9876500042' }).expect(200);
    await request(app).get('/api/employees/me').set(t).expect(401);

    const t2 = await fresh(2);
    await request(app).get('/api/employees/me').set(t2).expect(200);
    await request(app).put(`/api/employees/${emp.body.emp_id}`).set(A.owner).send({ role_id: 3 }).expect(200);
    await request(app).get('/api/employees/me').set(t2).expect(401);
    // The new session follows the new role: an ASM may not list shops (type 1).
    const t3 = await fresh(3);
    await request(app).get(`/api/shops/by-region?region_id=${id.regionA}&type=1`).set(t3).expect(403);
  });
});

describe('§2.5 subscription gate: every write is refused, every read works', () => {
  const multipart = (r, extra = {}) => {
    for (const [k, v] of Object.entries(extra)) r.field(k, v);
    return r.attach('image', PNG, { filename: 'p.png', contentType: 'image/png' });
  };
  test('is_paid = 0', async () => {
    const owner = await login(MOBILES.adminA);
    await q("UPDATE order_book.company SET is_paid = 0 WHERE company_id = 'C00001'");
    forgetAll();
    try {
      const writes = [
        ['POST', '/api/admins', A.owner, { admin_name: 'X', mobile_no: '9876500051' }],
        ['PUT', '/api/admins/me', A.owner, { admin_name: 'X' }],
        ['PUT', `/api/admins/${id.managerA}`, A.owner, { admin_name: 'X', mobile_no: '9876500052' }],
        ['DELETE', `/api/admins/${id.managerA}`, A.owner],
        ['POST', '/api/employees', A.owner, { emp_name: 'X', emp_mobile: '9876500053', role_id: 2 }],
        ['PUT', `/api/employees/${id.empA}`, A.so, { emp_name: 'X' }],
        ['POST', `/api/employees/${id.empA}/toggle-active`, A.owner],
        ['POST', `/api/employees/${id.empA}/id-proof`, A.owner, 'file'],
        ['POST', '/api/regions', A.owner, { region_name: 'X' }],
        ['PUT', `/api/regions/${id.regionA}`, A.owner, { region_name: 'X' }],
        ['DELETE', `/api/regions/${id.regionA}`, A.owner],
        ['POST', '/api/shops', A.so, 'file', { shop_name: 'X', type: '1' }],
        ['POST', `/api/shops/${id.shopA}/image`, A.so, 'file'],
        ['DELETE', `/api/shops/${id.shopA}`, A.so],
        ['POST', '/api/products', A.owner, { product_name: 'X' }],
        ['DELETE', '/api/products/subtypes', A.owner, [id.subA]],
        ['POST', '/api/orders', A.so, { shop_id: id.shopA, localOrderId: 'paywall-1', items: [{ product_id: id.productA, quantity: 1, price: 1 }] }],
        ['POST', '/api/orders/deliver', A.so, [{ order_id: 1, delivered_on: '2026-12-01' }]],
        ['POST', '/api/attendance/check-in', A.so, { latitude: 15, longitude: 73 }],
        ['POST', '/api/attendance/check-out', A.so, { latitude: 15, longitude: 73 }],
        ['POST', '/api/attendance/track', A.so, { points: [{ latitude: 15, longitude: 73 }] }],
        ['POST', '/api/visits', A.so, { lat: 15, lng: 73, localId: 'paywall-v' }],
        ['PATCH', '/api/regions/1', A.owner, {}],
      ];
      const dir = require('path').join(require('../../src/lib/uploads').ROOT, 'shop_images', 'C00001');
      const filesBefore = require('fs').existsSync(dir) ? require('fs').readdirSync(dir).length : 0;
      for (const [method, url, auth, body, fields] of writes) {
        let r = request(app)[method.toLowerCase()](url).set(auth);
        r = body === 'file' ? multipart(r, fields) : body ? r.send(body) : r;
        const res = await r;
        assert.equal(res.status, 403, `${method} ${url}`);
        assert.equal(res.body.code, 'SUBSCRIPTION_INACTIVE', `${method} ${url}`);
      }
      const filesAfter = require('fs').existsSync(dir) ? require('fs').readdirSync(dir).length : 0;
      assert.equal(filesAfter, filesBefore, 'no upload reached the disk');

      for (const [url, auth] of [['/api/orders', A.owner], ['/api/shops', A.owner], ['/api/employees', A.owner], ['/api/regions', A.so],
        ['/api/products', A.so], ['/api/products/report', A.owner], ['/api/attendance/report', A.owner], ['/api/attendance/live', A.owner],
        ['/api/orders/mine', A.so], ['/api/employees/me', A.so], ['/api/attendance/today', A.so], ['/api/admins', A.owner], ['/api/auth/me', A.so]]) {
        assert.equal((await request(app).get(url).set(auth)).status, 200, `GET ${url}`);
      }
      const r = await request(app).post('/api/auth/refresh').send({ refreshToken: owner.refreshToken }).expect(200);
      await request(app).post('/api/auth/logout').send({ refreshToken: r.body.refreshToken }).expect(200);
    } finally {
      await q("UPDATE order_book.company SET is_paid = NULL WHERE company_id = 'C00001'");
      forgetAll();
    }
  });
});

describe('§3.1 cross-tenant: company A using company B ids -> 404, never data', () => {
  test('every id-taking endpoint', async () => {
    const calls = [
      ['GET', `/api/employees/${id.empB}`], ['PUT', `/api/employees/${id.empB}`, { emp_name: 'X' }],
      ['GET', `/api/employees/${id.empB}/attendance`], ['GET', `/api/employees/${id.empB}/visits`],
      ['GET', `/api/employees/${id.empB}/visit-points`], ['GET', `/api/employees/${id.empB}/visit-orders`],
      ['POST', `/api/employees/${id.empB}/toggle-active`],
      ['PUT', `/api/regions/${id.regionB}`, { region_name: 'X' }], ['DELETE', `/api/regions/${id.regionB}`],
      ['GET', `/api/products/${id.productB}`], ['DELETE', '/api/products/subtypes', [id.subB]],
      ['POST', '/api/products', { product_id: id.productB, product_name: 'Hijack' }],
      ['PUT', `/api/admins/${id.ownerB}`, { admin_name: 'X', mobile_no: '9876500061' }], ['DELETE', `/api/admins/${id.ownerB}`],
      ['POST', '/api/orders', { shop_id: id.shopA, employee_id: id.empB, items: [{ product_id: id.productA, quantity: 1, price: 1 }] }],
      ['POST', '/api/orders', { shop_id: id.shopA, employee_id: id.empA, items: [{ product_id: id.productA, sub_item_id: id.subB, quantity: 1, price: 1 }] }],
      ['POST', '/api/orders/deliver', [{ order_id: id.orderB, delivered_on: '2026-12-01' }]],
      ['POST', '/api/employees', { emp_name: 'X', emp_mobile: '9876500062', role_id: 2, region_id: id.regionB }],
    ];
    for (const [method, url, body] of calls) {
      const res = await request(app)[method.toLowerCase()](url).set(A.owner).send(body);
      assert.equal(res.status, 404, `${method} ${url} ${JSON.stringify(body || '')}`);
    }
    await request(app).post(`/api/employees/${id.empB}/id-proof`).set(A.owner)
      .attach('image', PNG, { filename: 'p.png', contentType: 'image/png' }).expect(404);
    await request(app).post(`/api/shops/${id.shopB}/image`).set(A.so)
      .attach('image', PNG, { filename: 'p.png', contentType: 'image/png' }).expect(404);
    await request(app).post('/api/visits').set(A.so).send({ shop_id: id.shopB, lat: 15, lng: 73 }).expect(404);
    const byRegion = await request(app).get(`/api/shops/by-region?region_id=${id.regionB}&type=1`).set(A.owner);
    assert.ok(byRegion.status === 404 || (byRegion.status === 200 && byRegion.body.length === 0), 'no B shops');
    const shopForm = request(app).post('/api/shops').set(A.so).field('shop_name', 'X').field('type', '1').field('region_id', String(id.regionB));
    assert.equal((await shopForm).status, 404);
    const b = await q('SELECT emp_name, active_status FROM dbo.employee_login WHERE emp_id = @id', { id: id.empB });
    assert.deepEqual(b[0], { emp_name: 'Ehan B', active_status: 0 });
    const p = await q('SELECT product_name FROM dbo.products WHERE product_id = @id', { id: id.productB });
    assert.equal(p[0].product_name, 'Coffee');
  });

  test("a mixed delivery list (A's order + B's order) changes nothing", async () => {
    const mine = await request(app).post('/api/orders').set(A.so)
      .send({ shop_id: id.shopA, items: [{ product_id: id.productA, quantity: 1, price: 2 }] }).expect(201);
    await request(app).post('/api/orders/deliver').set(A.owner)
      .send([{ order_id: mine.body.order_id, delivered_on: '2026-12-01' }, { order_id: id.orderB, delivered_on: '2026-12-01' }]).expect(404);
    const rows = await q('SELECT order_id, is_delivered FROM order_book.orders WHERE order_id IN (@a, @b)', { a: mine.body.order_id, b: id.orderB });
    assert.ok(rows.every(r => r.is_delivered === 0));
  });

  test("a company cannot claim another company's employee by reusing their mobile", { todo: 'BUG-01' }, async () => {
    // Employee mobiles are unique per company only, and sign-in picks the newest employee row.
    await request(app).post('/api/employees').set(B.owner)
      .send({ emp_name: 'Copied', emp_mobile: MOBILES.empA, role_id: 2, region_id: id.regionB }).expect(201);
    const s = await login(MOBILES.empA);
    assert.equal(s.user.company_id, 'C00001', 'Esha must still sign in to her own company');
  });
});

describe('§3.2 role boundaries', () => {
  test('employee -> 403 on every admin route', async () => {
    const calls = [
      ['GET', '/api/orders'], ['GET', '/api/shops'], ['GET', '/api/products/report'], ['GET', '/api/attendance/live'],
      ['GET', '/api/attendance/report'], ['GET', '/api/employees'], ['GET', '/api/employees/mobile-check?mobile=9876543210'],
      ['POST', '/api/employees', { emp_name: 'X', emp_mobile: '9876500071', role_id: 2 }],
      ['POST', `/api/employees/${id.empA}/toggle-active`], ['POST', `/api/employees/${id.empA}/id-proof`],
      ['POST', '/api/regions', { region_name: 'X' }], ['PUT', `/api/regions/${id.regionA}`, { region_name: 'X' }],
      ['DELETE', `/api/regions/${id.regionA}`], ['POST', '/api/products', { product_name: 'X' }],
      ['DELETE', '/api/products/subtypes', [id.subA]], ['GET', '/api/admins'], ['GET', '/api/admins/me'],
      ['PUT', '/api/admins/me', { admin_name: 'X' }], ['POST', '/api/admins', { admin_name: 'X', mobile_no: '9876500072' }],
      ['PUT', `/api/admins/${id.managerA}`, { admin_name: 'X', mobile_no: '9876500073' }], ['DELETE', `/api/admins/${id.managerA}`],
    ];
    for (const [method, url, body] of calls) {
      const res = await request(app)[method.toLowerCase()](url).set(A.so).send(body);
      assert.equal(res.status, 403, `${method} ${url}`);
    }
  });
});

describe('§3.3 self or admin', () => {
  test('employee X cannot edit employee Y of the same company', async () => {
    await request(app).put(`/api/employees/${id.so2}`).set(A.so).send({ emp_name: 'Hacked' }).expect(403);
    await request(app).get(`/api/employees/${id.so2}/attendance`).set(A.so).expect(403);
  });

  test("self-edit ignores mobile, role, region, active_status and company_id", async () => {
    const before = (await q('SELECT emp_mobile, role_id, region_id, active_status, company_id FROM dbo.employee_login WHERE emp_id = @id', { id: id.so2 }))[0];
    await request(app).put(`/api/employees/${id.so2}`).set(A.so2)
      .send({ emp_name: 'Sonu Self', emp_mobile: '9876500081', role_id: 3, region_id: id.regionB, active_status: 1, company_id: 'C00002' }).expect(200);
    const after = (await q('SELECT emp_name, emp_mobile, role_id, region_id, active_status, company_id FROM dbo.employee_login WHERE emp_id = @id', { id: id.so2 }))[0];
    assert.equal(after.emp_name, 'Sonu Self');
    delete after.emp_name;
    assert.deepEqual(after, before);
  });

  test('admin sets a mobile already used by another employee -> 409 MOBILE_IN_USE', async () => {
    const res = await request(app).put(`/api/employees/${id.so2}`).set(A.owner).send({ emp_mobile: MOBILES.empA }).expect(409);
    assert.equal(res.body.code, 'MOBILE_IN_USE');
  });

  test('a manager cannot edit or remove the owner, nor remove themselves; a removed manager is signed out', async () => {
    await request(app).put(`/api/admins/${id.ownerA}`).set(A.manager).send({ admin_name: 'X', mobile_no: '9876500082' }).expect(403);
    await request(app).delete(`/api/admins/${id.ownerA}`).set(A.manager).expect(403);
    const self = await request(app).delete(`/api/admins/${id.managerA}`).set(A.manager).expect(403);
    assert.equal(self.body.error, 'You cannot remove yourself.');
    await request(app).get('/api/admins/me').set(A.manager).expect(200);
    await request(app).delete(`/api/admins/${id.managerA}`).set(A.owner).expect(200);
    await request(app).get('/api/admins/me').set(A.manager).expect(401);
  });
});

describe('§3.4 outlet types (beyond flows.test.js)', () => {
  test('SO cannot upload an image for a distributor; legacy NULL-type outlets work for SO and ASM', async () => {
    await request(app).post(`/api/shops/${id.depotA}/image`).set(A.so)
      .attach('image', PNG, { filename: 'p.png', contentType: 'image/png' }).expect(403);
    for (const who of [A.so, A.asm]) {
      await request(app).post('/api/visits').set(who).send({ shop_id: id.legacyA, lat: 15, lng: 73 }).expect(201);
      await request(app).post('/api/orders').set(who)
        .send({ shop_id: id.legacyA, items: [{ product_id: id.productA, quantity: 1, price: 1 }] }).expect(201);
    }
  });
});

describe('§5 superadmin panel', () => {
  const loginSa = (username, password, ip = '10.5.0.1') =>
    request(app).post('/api/superadmin/login').set(fromIp(ip)).send({ username, password });

  test('wrong username and wrong password look identical; the cookie is httpOnly, SameSite=Strict, path-scoped', async () => {
    const u = await loginSa('nobody', 'test-password');
    const p = await loginSa('superadmin', 'wrong');
    assert.equal(u.status, 401);
    assert.deepEqual([u.status, u.body], [p.status, p.body]);
    const ok = await loginSa('superadmin', 'test-password').expect(200);
    const cookie = ok.headers['set-cookie'][0];
    assert.match(cookie, /HttpOnly/);
    assert.match(cookie, /SameSite=Strict/);
    assert.match(cookie, /Path=\/api\/superadmin/);
  });

  test('the 6th login attempt in 15 minutes -> 429', () => withRateLimits(async () => {
    for (let i = 0; i < 5; i++) await loginSa('superadmin', 'wrong', '10.5.0.2').expect(401);
    await loginSa('superadmin', 'test-password', '10.5.0.2').expect(429);
  }));

  test('after logout the old cookie value no longer works', { todo: 'BUG-09' }, async () => {
    const ok = await loginSa('superadmin', 'test-password').expect(200);
    const cookie = ok.headers['set-cookie'][0].split(';')[0];
    await request(app).get('/api/superadmin/companies').set('Cookie', cookie).expect(200);
    await request(app).post('/api/superadmin/logout').set('Cookie', cookie).expect(200);
    await request(app).get('/api/superadmin/companies').set('Cookie', cookie).expect(401);
  });

  test('payments, toggles and company ids are validated', async () => {
    const ok = await loginSa('superadmin', 'test-password').expect(200);
    const cookie = ok.headers['set-cookie'][0].split(';')[0];
    const pay = (cid, body) => request(app).post(`/api/superadmin/companies/${cid}/payments`).set('Cookie', cookie).send(body);
    for (const amount of [-1, 0, 1.234, 1e9, 'abc']) {
      assert.equal((await pay('C00002', { payment_amount: amount, payment_date: '2026-12-01' })).status, 400, String(amount));
    }
    for (const d of ['01-12-2026', '2026/12/01', '']) {
      assert.equal((await pay('C00002', { payment_amount: 10, payment_date: d })).status, 400, d);
    }
    await pay('C99999', { payment_amount: 10, payment_date: '2026-12-01' }).expect(404);
    await request(app).post('/api/superadmin/companies/bad%20id!/verify').set('Cookie', cookie).expect(400);
    await request(app).post('/api/superadmin/companies/C00002/paid').set('Cookie', cookie).send({ is_paid: 2 }).expect(400);
  });

  test('an impossible calendar date -> 400 (today 2026-02-31 is stored as 3 March)', { todo: 'BUG-10' }, async () => {
    const ok = await loginSa('superadmin', 'test-password').expect(200);
    const cookie = ok.headers['set-cookie'][0].split(';')[0];
    const res = await request(app).post('/api/superadmin/companies/C00002/payments').set('Cookie', cookie)
      .send({ payment_amount: 10, payment_date: '2026-02-31' });
    assert.equal(res.status, 400);
  });

  test('a payment dated in the future is refused', { todo: 'BUG-25' }, async () => {
    const ok = await loginSa('superadmin', 'test-password').expect(200);
    const cookie = ok.headers['set-cookie'][0].split(';')[0];
    await request(app).post('/api/superadmin/companies/C00002/payments').set('Cookie', cookie)
      .send({ payment_amount: 10, payment_date: '2099-01-01' }).expect(400);
  });
});

describe('§6 API hardening', () => {
  test('a JSON body over 100 kb -> 413', async () => {
    await request(app).post('/api/regions').set(A.owner).send({ region_name: 'x'.repeat(120 * 1024) }).expect(413);
  });

  test('wrong Content-Type (text/plain, form) -> 400, not 500', { todo: 'BUG-05' }, async () => {
    const res = await request(app).post('/api/regions').set(A.owner).set('Content-Type', 'text/plain').send('region_name=X');
    assert.equal(res.status, 400);
    const res2 = await request(app).post('/api/orders/deliver').set(A.owner).type('form').send('order_id=1');
    assert.equal(res2.status, 400);
  });

  test('array where an object is expected, and the reverse -> 400', async () => {
    await request(app).post('/api/regions').set(A.owner).send([{ region_name: 'X' }]).expect(400);
    await request(app).post('/api/orders/deliver').set(A.owner).send({ order_id: 1, delivered_on: '2026-12-01' }).expect(400);
    await request(app).delete('/api/products/subtypes').set(A.owner).send({ 0: id.subA }).expect(400);
  });

  test('null entries inside arrays -> 400, not 500', { todo: 'BUG-05' }, async () => {
    const order = await request(app).post('/api/orders').set(A.so).send({ shop_id: id.shopA, items: [null] });
    assert.equal(order.status, 400, 'orders items [null]');
    const product = await request(app).post('/api/products').set(A.owner).send({ product_name: 'P', subtypes: 'x' });
    assert.equal(product.status, 400, 'products subtypes "x"');
    const product2 = await request(app).post('/api/products').set(A.owner).send({ product_name: 'P', subtypes: [null] });
    assert.equal(product2.status, 400, 'products subtypes [null]');
  });

  test('prototype pollution payloads change nothing', async () => {
    const raw = '{"region_name":"Proto","__proto__":{"polluted":true},"constructor":{"prototype":{"polluted2":true}}}';
    await request(app).post('/api/regions').set(A.owner).set('Content-Type', 'application/json').send(raw).expect(201);
    assert.equal({}.polluted, undefined);
    assert.equal({}.polluted2, undefined);
    const raw2 = '{"mobile_no":"9876500091","__proto__":{"isAdmin":true,"kind":"admin"}}';
    await request(app).post('/api/auth/otp/send').set('Content-Type', 'application/json').send(raw2).expect(200);
    assert.equal({}.isAdmin, undefined);
  });

  test('odd ids are a clean 400 or 404', async () => {
    for (const bad of ['0', '-1', '1.5', '1e3', '0x10', '%20%207%20', '2147483648', '9'.repeat(40), 'abc', '1;DROP']) {
      const res = await request(app).get(`/api/products/${bad}`).set(A.owner);
      assert.ok([400, 404].includes(res.status), `${bad} -> ${res.status}`);
      assert.ok(!res.body.product, `${bad} returned data`);
    }
  });

  test('CORS: unknown origins get no allow header; the configured origin passes preflight', async () => {
    const evil = await request(app).get('/api/health').set('Origin', 'https://evil.example');
    assert.equal(evil.headers['access-control-allow-origin'], undefined);
    const origin = config.corsOrigins[0];
    const pre = await request(app).options('/api/regions').set('Origin', origin)
      .set('Access-Control-Request-Method', 'POST').set('Access-Control-Request-Headers', 'authorization,content-type');
    assert.equal(pre.status, 204);
    assert.equal(pre.headers['access-control-allow-origin'], origin);
    assert.equal(pre.headers['access-control-allow-credentials'], 'true');
  });

  test('security headers on API and page responses; no X-Powered-By', async () => {
    for (const res of [await request(app).get('/api/health'), await request(app).get('/'), await request(app).get('/nope')]) {
      assert.equal(res.headers['x-powered-by'], undefined);
      assert.equal(res.headers['x-content-type-options'], 'nosniff');
      assert.equal(res.headers['x-frame-options'], 'SAMEORIGIN');
      assert.match(res.headers['content-security-policy'], /script-src 'self'/);
    }
  });

  test('legacy routes are gone', async () => {
    for (const [method, url] of [['get', '/users'], ['post', '/insert'], ['post', '/login'], ['post', '/login/Createlogin'],
      ['get', '/superAdmin/getAll'], ['get', '/upload/EmployeeIdProof/1/x.jpg'], ['get', '/uploads/shop_images/x.jpg']]) {
      const res = await request(app)[method](url);
      assert.equal(res.status, 404, `${method} ${url}`);
    }
    const api = await request(app).get('/api/users').set(A.owner).expect(404);
    assert.deepEqual(api.body, { error: 'Not found' });
  });

  test('rate limits are per user when signed in: one employee hitting the check-out limit does not block another on the same IP', () => withRateLimits(async () => {
    const ip = fromIp('10.6.0.1');
    for (let i = 0; i < 10; i++) await request(app).post('/api/attendance/check-out').set(A.asm).set(ip).send({ latitude: 15, longitude: 73 }).expect(200);
    await request(app).post('/api/attendance/check-out').set(A.asm).set(ip).send({ latitude: 15, longitude: 73 }).expect(429);
    await request(app).post('/api/attendance/check-out').set(B.so).set(ip).send({ latitude: 15, longitude: 73 }).expect(200);
  }));

  test('the 31st upload in 15 minutes -> 429; the 121st tracking call in an hour -> 429', () => withRateLimits(async () => {
    for (let i = 0; i < 30; i++) await request(app).post(`/api/shops/${id.shopA}/image`).set(A.so2).expect(400); // no file
    await request(app).post(`/api/shops/${id.shopA}/image`).set(A.so2).expect(429);
    for (let i = 0; i < 120; i++) await request(app).post('/api/attendance/track').set(A.so2).send({ points: [{ latitude: 15, longitude: 73 }] }).expect(200);
    await request(app).post('/api/attendance/track').set(A.so2).send({ points: [{ latitude: 15, longitude: 73 }] }).expect(429);
  }));
});
