// Sign-in → session → logout, one describe per step, against a real test DB.
// Demo numbers (helpers.MOBILES) sign in with DEMO_OTP 123456; other numbers
// get a known code written straight to the DB with setOtp().
const { describe, test, before, after, beforeEach, afterEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const axios = require('axios');
const bcrypt = require('bcrypt');
const { app, request, reset, login, bearer, MOBILES } = require('./helpers');
const { sql, getPool, close } = require('../../src/db');
const config = require('../../src/config');
const tokens = require('../../src/lib/tokens');

const send = mobile_no => request(app).post('/api/auth/otp/send').send({ mobile_no });
const verify = (mobile_no, otp) => request(app).post('/api/auth/otp/verify').send({ mobile_no, otp });
const register = (token, body) => {
  const req = request(app).post('/api/auth/register');
  return (token ? req.set(bearer(token)) : req).send(body);
};
const refresh = refreshToken => request(app).post('/api/auth/refresh').send({ refreshToken });
const logout = refreshToken => request(app).post('/api/auth/logout').send({ refreshToken });
const me = token => request(app).get('/api/auth/me').set(bearer(token));

// Dates go in from the Node clock, as the service writes them, so DB/app
// clock skew cannot flip an expiry check.
const q = async (text, inputs = {}) => {
  const r = (await getPool()).request();
  for (const [k, v] of Object.entries(inputs)) {
    if (v instanceof Date) r.input(k, sql.DateTime2, v);
    else r.input(k, v);
  }
  return (await r.query(text)).recordset;
};

// A known, valid OTP for a non-demo number (what WhatsApp would have delivered).
async function setOtp(mobile, otp, { expiresInMs = 5 * 60 * 1000 } = {}) {
  await q(`INSERT INTO order_book.otp_verification (mobile_no, otp_hash, expires_at, attempts, is_verified, created_at)
           VALUES (@m, @h, @exp, 0, 0, @now)`,
  { m: mobile, h: await bcrypt.hash(otp, 4), exp: new Date(Date.now() + expiresInMs), now: new Date() });
}

// Fresh unregistered numbers per test, so per-number limits never collide.
let seq = 0;
const freshMobile = () => `97${String(Date.now() % 1e6).padStart(6, '0')}${String(seq++ % 100).padStart(2, '0')}`;

before(reset);
after(close);

describe('Step 1: request an OTP (POST /api/auth/otp/send)', () => {
  for (const bad of [undefined, '', 'abcdefghij', '98765', '98765432101234', '5123456789', '+1 415 555 0100']) {
    test(`rejects an invalid number: ${JSON.stringify(bad)}`, async () => {
      const res = await send(bad);
      assert.equal(res.status, 400);
      assert.equal(res.body.error, 'Enter a valid 10-digit mobile number');
    });
  }

  test('accepts +91, 0-prefixed and spaced numbers and stores the bare 10 digits', async () => {
    const m = freshMobile();
    await send(`+91 ${m.slice(0, 5)} ${m.slice(5)}`).expect(200);
    const rows = await q('SELECT mobile_no FROM order_book.otp_verification WHERE mobile_no = @m', { m });
    assert.equal(rows.length, 1);
  });

  test('registered and unknown numbers get the identical response (no account enumeration)', async () => {
    const known = await send(MOBILES.empA).expect(200);
    const unknown = await send(freshMobile()).expect(200);
    assert.deepEqual(known.body, unknown.body);
    assert.deepEqual(known.body, { status: 1, message: 'OTP sent successfully' });
  });

  test('stores only a bcrypt hash that expires in about 5 minutes', async () => {
    const m = freshMobile();
    await send(m).expect(200);
    const [row] = await q('SELECT otp_hash, expires_at FROM order_book.otp_verification WHERE mobile_no = @m', { m });
    assert.match(row.otp_hash, /^\$2[aby]\$/);
    const ttl = (row.expires_at.getTime() - Date.now()) / 1000;
    assert.ok(ttl > 280 && ttl <= 300, `ttl ${ttl}s`);
  });

  test('a 4th request within 10 minutes is refused with 429', async () => {
    const m = freshMobile();
    for (let i = 0; i < 3; i++) await send(m).expect(200);
    const res = await send(m);
    assert.equal(res.status, 429);
    assert.equal(res.body.code, 'RATE_LIMITED');
  });

  describe('real WhatsApp delivery (Meta API stubbed)', () => {
    let savedWa;
    beforeEach(() => {
      savedWa = config.whatsapp;
      config.whatsapp = { token: 'test-token', phoneNumberId: '1234567890', template: 'otp_tpl', language: 'en_US', apiVersion: 'v23.0' };
      config.isTest = false; // take the production path for this request
    });
    afterEach(() => {
      config.isTest = true;
      config.whatsapp = savedWa;
      mock.restoreAll();
    });

    test('the code sent over WhatsApp is the one that verifies the number', async () => {
      const m = freshMobile(); // seeded users are demo numbers, which skip WhatsApp
      const post = mock.method(axios, 'post', async () => ({ data: { messages: [{ id: 'wamid.1' }] } }));
      await send(m).expect(200);
      assert.equal(post.mock.callCount(), 1);
      const body = post.mock.calls[0].arguments[1];
      assert.equal(body.to, `91${m}`);
      assert.equal(post.mock.calls[0].arguments[2].headers.Authorization, 'Bearer test-token');
      const sentCode = body.template.components[0].parameters[0].text;
      assert.match(sentCode, /^\d{6}$/);
      config.isTest = true;
      assert.equal((await verify(m, sentCode === '000000' ? '111111' : '000000')).status, 400);
      const res = await verify(m, sentCode).expect(200);
      assert.ok(res.body.signupToken);
    });

    test('Meta rejecting the message -> 502, nothing stored, the token never reaches the client', async () => {
      const m = freshMobile();
      mock.method(axios, 'post', async () => {
        throw Object.assign(new Error('Request failed'), {
          response: { status: 400, data: { error: { message: '(#131030) Recipient phone number not in allowed list', code: 131030, fbtrace_id: 'x' } } },
          config: { headers: { Authorization: 'Bearer test-token' } },
        });
      });
      const res = await send(m);
      assert.equal(res.status, 502);
      assert.equal(res.body.error, 'Could not send the OTP. Please try again.');
      assert.ok(!JSON.stringify(res.body).includes('test-token'));
      const rows = await q('SELECT 1 AS x FROM order_book.otp_verification WHERE mobile_no = @m', { m });
      assert.equal(rows.length, 0, 'no usable OTP row when the message was not sent');
    });

    test('WhatsApp not configured -> 502 instead of a silent success', async () => {
      config.whatsapp = { ...config.whatsapp, token: undefined };
      const post = mock.method(axios, 'post', async () => ({ data: {} }));
      const res = await send(freshMobile());
      assert.equal(res.status, 502);
      assert.equal(post.mock.callCount(), 0);
    });

    test('demo numbers never trigger a WhatsApp message', async () => {
      const post = mock.method(axios, 'post', async () => ({ data: { messages: [{ id: 'x' }] } }));
      await send(MOBILES.empA).expect(200);
      assert.equal(post.mock.callCount(), 0);
    });
  });
});

describe('Step 2: verify the OTP (POST /api/auth/otp/verify)', () => {
  for (const bad of [undefined, '', '12345', '1234567', 'abcdef', '12 456']) {
    test(`rejects a malformed code: ${JSON.stringify(bad)}`, async () => {
      const res = await verify(MOBILES.adminA, bad);
      assert.equal(res.status, 400);
      assert.equal(res.body.error, 'Enter the 6-digit OTP');
    });
  }

  test('no OTP requested -> 400 "request an OTP first"', async () => {
    const res = await verify(freshMobile(), '123456');
    assert.equal(res.status, 400);
    assert.equal(res.body.code, 'OTP_INVALID');
    assert.equal(res.body.error, 'Please request an OTP first.');
  });

  test('wrong code -> 400 and no tokens', async () => {
    const m = freshMobile();
    await setOtp(m, '111111');
    const res = await verify(m, '222222');
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'Invalid OTP');
    assert.equal(res.body.accessToken, undefined);
    assert.equal(res.body.signupToken, undefined);
  });

  test('expired code -> 400 "expired", even when the digits are right', async () => {
    const m = freshMobile();
    await setOtp(m, '111111', { expiresInMs: -1000 });
    const res = await verify(m, '111111');
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'This OTP has expired. Please request a new one.');
  });

  test('only the newest code works', async () => {
    const m = freshMobile();
    await setOtp(m, '111111');
    await new Promise(r => setTimeout(r, 20));
    await setOtp(m, '222222');
    assert.equal((await verify(m, '111111')).status, 400);
    assert.equal((await verify(m, '222222')).status, 200);
  });

  test('a code works once', async () => {
    const m = freshMobile();
    await setOtp(m, '333333');
    await verify(m, '333333').expect(200);
    const again = await verify(m, '333333');
    assert.equal(again.status, 400);
    assert.equal(again.body.error, 'Please request an OTP first.');
  });

  test('a correct code after a few mistakes still works and resets the failure count', async () => {
    const m = freshMobile();
    await setOtp(m, '444444');
    for (let i = 0; i < 4; i++) assert.equal((await verify(m, '000000')).status, 400);
    await verify(m, '444444').expect(200);
    await setOtp(m, '555555');
    for (let i = 0; i < 4; i++) assert.equal((await verify(m, '000000')).status, 400, 'not locked: counter was reset');
  });

  test('5 wrong codes lock the number (423 + Retry-After), and the right code is refused while locked', async () => {
    const m = freshMobile();
    await setOtp(m, '666666');
    let res;
    for (let i = 0; i < 5; i++) res = await verify(m, '000000');
    assert.equal(res.status, 423);
    assert.equal(res.body.code, 'LOCKED');
    assert.ok(Number(res.headers['retry-after']) > 0);
    assert.equal((await verify(m, '666666')).status, 423);
    assert.equal((await send(m)).status, 423);
  });

  test('admin: signed in with tokens, role 1 and the profile the app stores', async () => {
    await send(`+91${MOBILES.adminA}`).expect(200);
    const { body } = await verify(`0${MOBILES.adminA}`, '123456').expect(200);
    assert.equal(body.registered, true);
    assert.ok(body.accessToken && body.refreshToken);
    assert.equal(body.roleId, 1);
    assert.equal(body.mobile, MOBILES.adminA);
    assert.equal(body.signupToken, undefined);
    assert.equal(body.user.name, 'Asha Admin');
    assert.equal(body.user.company_id, 'C00001');
    assert.equal(body.user.company_name, 'Alpha Traders');
    assert.equal(body.user.role_id, 1);
    assert.equal(body.user.is_superadmin, true);
    assert.ok(Number.isInteger(body.user.user_id));
  });

  test('employee: signed in with role 2 and their region', async () => {
    const body = await login(MOBILES.empA);
    assert.equal(body.registered, true);
    assert.equal(body.roleId, 2);
    assert.equal(body.user.name, 'Esha A');
    assert.ok(Number.isInteger(body.user.region_id));
  });

  test('unknown number: no session, a sign-up token instead', async () => {
    const m = freshMobile();
    await setOtp(m, '777777');
    const { body } = await verify(m, '777777').expect(200);
    assert.equal(body.registered, false);
    assert.ok(body.signupToken);
    assert.equal(body.accessToken, undefined);
    assert.equal(body.refreshToken, undefined);
  });

  test('a disabled employee is refused with 403 ACCOUNT_DISABLED', async () => {
    await q('UPDATE dbo.employee_login SET active_status = 1 WHERE emp_mobile = @m', { m: MOBILES.empB });
    try {
      await send(MOBILES.empB).expect(200);
      const res = await verify(MOBILES.empB, '123456');
      assert.equal(res.status, 403);
      assert.equal(res.body.code, 'ACCOUNT_DISABLED');
    } finally {
      await q('UPDATE dbo.employee_login SET active_status = 0 WHERE emp_mobile = @m', { m: MOBILES.empB });
    }
  });
});

describe('Step 3: sign up a new company (POST /api/auth/register)', () => {
  const valid = { admin_name: 'Neha Owner', company_name: 'Delta Retail', email: '', address: 'Main Road, Vengurla', gstin_no: '27aapfu0939f1zv' };
  const signupToken = async () => {
    const m = freshMobile();
    await setOtp(m, '888888');
    return { m, token: (await verify(m, '888888').expect(200)).body.signupToken };
  };

  test('without a sign-up token -> 401', async () => {
    const res = await register(null, valid);
    assert.equal(res.status, 401);
    assert.equal(res.body.code, 'SIGNUP_TOKEN_INVALID');
  });

  test('a forged, expired, or access token is not a sign-up token', async () => {
    const forged = 'eyJhbGciOiJIUzI1NiJ9.eyJtb2JpbGUiOiI5MDAwMDAwMDk5IiwidHlwIjoic2lnbnVwIn0.x';
    const expired = tokens.signTyped('signup', { mobile: freshMobile() }, -10);
    const { accessToken } = await login(MOBILES.adminA);
    for (const t of [forged, expired, accessToken]) assert.equal((await register(t, valid)).status, 401);
  });

  for (const [field, value, message] of [
    ['admin_name', '', /admin_name is required/],
    ['company_name', undefined, /company_name is required/],
    ['company_name', 'x'.repeat(101), /company_name must be at most 100/],
    ['email', 'not-an-email', /email is not a valid email/],
    ['address', 'y'.repeat(251), /address must be at most 250/],
    ['gstin_no', '12345', /gstin_no must be a 15-character GSTIN/],
  ]) {
    test(`validation: ${field}=${JSON.stringify(value)?.slice(0, 20)} -> 400`, async () => {
      const { token } = await signupToken();
      const res = await register(token, { ...valid, [field]: value });
      assert.equal(res.status, 400);
      assert.match(res.body.error, message);
    });
  }

  test('full journey: register -> signed in at once as owner admin, company flagged unverified', async () => {
    const { m, token } = await signupToken();
    const reg = await register(token, { ...valid, email: `owner${seq}@delta.test` }).expect(201);
    assert.match(reg.body.company_id, /^C\d{5}$/);
    assert.equal(reg.body.message, 'Registration successful');
    assert.equal(reg.body.registered, true);
    assert.ok(reg.body.accessToken && reg.body.refreshToken, 'signed in straight from sign-up');
    assert.equal(reg.body.roleId, 1);
    assert.equal(reg.body.user.company_name, 'Delta Retail');
    assert.equal(reg.body.user.is_superadmin, true, 'the registering admin owns the company');

    const [company] = await q('SELECT is_verified, gstin_no FROM order_book.company WHERE company_id = @c', { c: reg.body.company_id });
    assert.equal(company.is_verified, 1, 'flagged unverified for the superadmin panel');
    assert.equal(company.gstin_no, '27AAPFU0939F1ZV', 'GSTIN stored upper-case');

    // Unverified companies work fully: API reads and writes, refresh, and OTP sign-in.
    await me(reg.body.accessToken).expect(200);
    await request(app).post('/api/regions').set(bearer(reg.body.accessToken)).send({ region_name: 'East' }).expect(201);
    await refresh(reg.body.refreshToken).expect(200);
    await setOtp(m, '999999');
    const again = await verify(m, '999999').expect(200);
    assert.equal(again.body.registered, true);
    assert.equal(again.body.user.is_verified, 1);

    // Verifying only flips the flag.
    const sa = await request(app).post('/api/superadmin/login').send({ username: 'superadmin', password: 'test-password' });
    await request(app).post(`/api/superadmin/companies/${reg.body.company_id}/verify`).set('Cookie', sa.headers['set-cookie'][0]).expect(200);
    const { body } = await me(again.body.accessToken).expect(200);
    assert.equal(body.is_verified, 0);
  });

  test('the same number cannot register twice -> 409', async () => {
    const { token } = await signupToken();
    await register(token, valid).expect(201);
    const again = await register(token, { ...valid, company_name: 'Second Co' });
    assert.equal(again.status, 409);
    assert.equal(again.body.code, 'ALREADY_REGISTERED');
  });

  test('an email already used by another admin -> 409', async () => {
    const email = `dup${Date.now()}@x.test`;
    await register((await signupToken()).token, { ...valid, email }).expect(201);
    const res = await register((await signupToken()).token, { ...valid, email });
    assert.equal(res.status, 409);
  });

  test('optional fields may be left out', async () => {
    const { token } = await signupToken();
    await register(token, { admin_name: 'Min', company_name: 'Minimal Co' }).expect(201);
  });
});

describe('Step 4: use the session (GET /api/auth/me)', () => {
  test('the access token returns the signed-in profile', async () => {
    const { accessToken } = await login(MOBILES.empA);
    const { body } = await me(accessToken).expect(200);
    assert.equal(body.mobile_no, MOBILES.empA);
    assert.equal(body.role_id, 2);
  });

  test('no token -> 401 AUTH_REQUIRED; a bad or sign-up token -> 401', async () => {
    const none = await request(app).get('/api/auth/me');
    assert.equal(none.status, 401);
    assert.equal(none.body.code, 'AUTH_REQUIRED');
    assert.equal((await me('garbage')).body.code, 'TOKEN_INVALID');
    const signup = tokens.signTyped('signup', { mobile: freshMobile() }, '15m');
    assert.equal((await me(signup)).status, 401);
  });
});

describe('Step 5: renew the session (POST /api/auth/refresh)', () => {
  test('rotates both tokens; the new access token works', async () => {
    const s = await login(MOBILES.adminA);
    const { body } = await refresh(s.refreshToken).expect(200);
    assert.ok(body.accessToken && body.refreshToken);
    assert.notEqual(body.refreshToken, s.refreshToken);
    assert.equal(body.roleId, 1);
    await me(body.accessToken).expect(200);
  });

  test('missing, garbage, oversized token -> 401 SESSION_EXPIRED', async () => {
    for (const t of [undefined, '', 'nope', 'x'.repeat(201)]) {
      const res = await refresh(t);
      assert.equal(res.status, 401);
      assert.equal(res.body.code, 'SESSION_EXPIRED');
    }
  });

  test('an expired refresh token -> 401', async () => {
    const s = await login(MOBILES.adminA);
    await q('UPDATE dbo.refresh_tokens SET expires_at = @past WHERE token_hash = @h', { past: new Date(Date.now() - 60000), h: tokens.hashToken(s.refreshToken) });
    assert.equal((await refresh(s.refreshToken)).status, 401);
  });

  test('a double refresh within the grace window fails without ending the session', async () => {
    const s = await login(MOBILES.adminA);
    const r1 = await refresh(s.refreshToken).expect(200);
    assert.equal((await refresh(s.refreshToken)).status, 401);
    await refresh(r1.body.refreshToken).expect(200);
  });

  test('replaying a rotated token later ends the whole login (stolen-token defence)', async () => {
    const s = await login(MOBILES.adminA);
    const r1 = await refresh(s.refreshToken).expect(200);
    await q('UPDATE dbo.refresh_tokens SET revoked_at = @past WHERE token_hash = @h', { past: new Date(Date.now() - 60000), h: tokens.hashToken(s.refreshToken) });
    assert.equal((await refresh(s.refreshToken)).status, 401);
    assert.equal((await refresh(r1.body.refreshToken)).status, 401, 'the legitimate newer token is revoked too');
  });

  test('a disabled account cannot refresh', async () => {
    const s = await login(MOBILES.empB);
    await q('UPDATE dbo.employee_login SET active_status = 1 WHERE emp_mobile = @m', { m: MOBILES.empB });
    try {
      const res = await refresh(s.refreshToken);
      assert.equal(res.status, 401);
      assert.equal(res.body.code, 'ACCOUNT_DISABLED');
    } finally {
      await q('UPDATE dbo.employee_login SET active_status = 0 WHERE emp_mobile = @m', { m: MOBILES.empB });
      require('../../src/middleware/auth').forgetAll();
    }
  });
});

describe('Step 6: sign out (POST /api/auth/logout)', () => {
  test('revokes the refresh token and every token rotated from it', async () => {
    const s = await login(MOBILES.adminA);
    const r1 = await refresh(s.refreshToken).expect(200);
    await logout(r1.body.refreshToken).expect(200);
    assert.equal((await refresh(r1.body.refreshToken)).status, 401);
  });

  test('signing out on one device keeps the other device signed in', async () => {
    const phone = await login(MOBILES.adminA);
    const tablet = await login(MOBILES.adminA);
    await logout(phone.refreshToken).expect(200);
    assert.equal((await refresh(phone.refreshToken)).status, 401);
    await refresh(tablet.refreshToken).expect(200);
  });

  test('always succeeds, even with an unknown, empty or missing token (the app signs out locally regardless)', async () => {
    for (const t of [undefined, '', 'unknown-token']) {
      const res = await logout(t).expect(200);
      assert.deepEqual(res.body, { success: true, message: 'Logout successful' });
    }
  });

  test('can sign in again after signing out', async () => {
    const s = await login(MOBILES.empA);
    await logout(s.refreshToken).expect(200);
    const again = await login(MOBILES.empA);
    assert.ok(again.accessToken);
    await me(again.accessToken).expect(200);
  });
});
