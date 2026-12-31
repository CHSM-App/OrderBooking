// Startup configuration edge cases (TEST_PROMPT.md §1). config.load() re-reads
// process.env, so each test sets a scenario and restores the environment.
// { todo: 'BUG-nn' } marks a known failure from docs/test-report-2026-12-21.md.
const { describe, test, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const config = require('../../src/config');

const KEYS = ['NODE_ENV', 'DB_USER', 'DB_PASSWORD', 'DB_SERVER', 'DB_NAME', 'JWT_SECRET_KEY', 'SUPERADMIN_ID',
  'SUPERADMIN_PASSWORD_HASH', 'CORS_ORIGINS', 'PUBLIC_BASE_URL', 'TRUST_PROXY', 'DEMO_MOBILES', 'DEMO_OTP',
  'WHATSAPP_ACCESS_TOKEN', 'WHATSAPP_PHONE_NUMBER_ID', 'WHATSAPP_OTP_TEMPLATE', 'GOOGLE_MAP_DIRECTIONS_API_KEY'];
const STRONG = 'k3y-that-is-long-enough-and-random-0123456789';

describe('config.load()', () => {
  let saved;
  beforeEach(() => {
    saved = Object.fromEntries(KEYS.map(k => [k, process.env[k]]));
    Object.assign(process.env, {
      DB_USER: 'u', DB_PASSWORD: 'p', DB_SERVER: 's', DB_NAME: 'n', JWT_SECRET_KEY: STRONG,
      CORS_ORIGINS: 'https://a.example', PUBLIC_BASE_URL: 'https://a.example', TRUST_PROXY: '1',
      WHATSAPP_ACCESS_TOKEN: 't', WHATSAPP_PHONE_NUMBER_ID: '123', WHATSAPP_OTP_TEMPLATE: 'otp', GOOGLE_MAP_DIRECTIONS_API_KEY: 'g',
    });
  });
  afterEach(() => {
    for (const k of KEYS) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
  });
  const problems = () => config.load().problems;

  test('1.1 every missing required variable is listed in one go', () => {
    process.env.NODE_ENV = 'production';
    for (const k of ['DB_USER', 'DB_SERVER', 'JWT_SECRET_KEY', 'SUPERADMIN_ID']) delete process.env[k];
    const p = problems();
    for (const k of ['DB_USER', 'DB_SERVER', 'JWT_SECRET_KEY', 'SUPERADMIN_ID']) assert.ok(p.includes(`${k} is missing`), k);
  });

  test('1.2 an unknown NODE_ENV is refused', () => {
    process.env.NODE_ENV = 'staging';
    assert.ok(problems().some(p => p.startsWith('NODE_ENV must be one of')));
  });

  test('1.3 weak JWT secrets are refused', () => {
    for (const s of ['secret', 'changeme', 'TEST', 'x'.repeat(31)]) {
      process.env.JWT_SECRET_KEY = s;
      assert.ok(problems().some(p => p.startsWith('JWT_SECRET_KEY is weak')), s);
    }
    process.env.JWT_SECRET_KEY = STRONG;
    assert.ok(!problems().some(p => p.startsWith('JWT_SECRET_KEY')));
  });

  test('CORS_ORIGINS refuses * and anything that is not a bare http(s) origin', () => {
    for (const o of ['*', 'a.example', 'https://a.example/path', 'ftp://a.example']) {
      process.env.CORS_ORIGINS = o;
      assert.ok(problems().some(p => p.includes(`"${o}"`)), o);
    }
  });

  test('1.4 production without CORS_ORIGINS, PUBLIC_BASE_URL or TRUST_PROXY fails closed', { todo: 'BUG-20' }, () => {
    process.env.NODE_ENV = 'production';
    for (const k of ['CORS_ORIGINS', 'PUBLIC_BASE_URL', 'TRUST_PROXY']) delete process.env[k];
    const p = problems();
    for (const k of ['CORS_ORIGINS', 'PUBLIC_BASE_URL', 'TRUST_PROXY']) assert.ok(p.includes(`${k} is missing`), k);
  });

  test('1.5 DEMO_MOBILES without a 6-digit DEMO_OTP is refused; DEMO_OTP alone enables nobody', () => {
    process.env.DEMO_MOBILES = '9000000001';
    for (const otp of ['', '12345', 'abcdef']) {
      process.env.DEMO_OTP = otp;
      assert.ok(problems().includes('DEMO_OTP must be 6 digits when DEMO_MOBILES is set'), otp);
    }
    delete process.env.DEMO_MOBILES;
    process.env.DEMO_OTP = '123456';
    assert.deepEqual(config.load().config.demo.mobiles, []);
  });

  test('FIREBASE_SERVICE_ACCOUNT: the key\'s JSON inline, or nothing; a broken key is a problem', () => {
    const key = { type: 'service_account', project_id: 'rp', client_email: 'a@rp.iam.gserviceaccount.com', private_key: '-----BEGIN PRIVATE KEY-----\nx\n-----END PRIVATE KEY-----\n' };
    try {
      process.env.FIREBASE_SERVICE_ACCOUNT = ` ${JSON.stringify(key)} `;
      assert.deepEqual(config.load().config.firebase, key);
      for (const v of ['{"project_id":"rp"}', '{not json', 'C:/no/such/key.json']) {
        process.env.FIREBASE_SERVICE_ACCOUNT = v;
        assert.equal(config.load().config.firebase, null, v);
        assert.ok(problems().some(p => p.startsWith('FIREBASE_SERVICE_ACCOUNT')), v);
      }
    } finally {
      process.env.FIREBASE_SERVICE_ACCOUNT = '';
    }
    assert.equal(config.load().config.firebase, null);
  });

  test('TRUST_PROXY must be a non-negative integer', () => {
    for (const v of ['-1', '1.5', 'true']) {
      process.env.TRUST_PROXY = v;
      assert.ok(problems().includes('TRUST_PROXY must be a non-negative integer'), v);
    }
  });
});
