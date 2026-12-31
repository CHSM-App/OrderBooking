// FCM pushes over the HTTP v1 API with a service-account key (axios stubbed: no network).
const { test, afterEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const axios = require('axios');
const jwt = require('jsonwebtoken');
const config = require('../../src/config');
const { push } = require('../../src/lib/notify');

const { privateKey, publicKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048,
  privateKeyEncoding: { type: 'pkcs8', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } });
const key = () => ({ project_id: 'rp-test', client_email: 'push@rp-test.iam.gserviceaccount.com', private_key: privateKey });
const google = { data: { access_token: 'ya29.token', expires_in: 3599 } };

afterEach(() => {
  config.firebase = null;
  mock.restoreAll();
});

test('gets a Google token signed with the key, then sends one message per phone', async () => {
  config.firebase = key();
  const post = mock.method(axios, 'post', async url => (url.includes('oauth2') ? google : { data: { name: 'm' } }));
  assert.deepEqual(await push(['phoneA', 'phoneB'], '2 deliveries today', 'Shop A, Shop B'), []);

  const [auth, ...sends] = post.mock.calls.map(c => c.arguments);
  assert.equal(auth[0], 'https://oauth2.googleapis.com/token');
  const claims = jwt.verify(auth[1].get('assertion'), publicKey, { algorithms: ['RS256'] });
  assert.equal(claims.iss, 'push@rp-test.iam.gserviceaccount.com');
  assert.equal(claims.scope, 'https://www.googleapis.com/auth/firebase.messaging');
  assert.deepEqual(sends.map(([, body]) => body.message.token), ['phoneA', 'phoneB']);
  for (const [url, body, opts] of sends) {
    assert.equal(url, 'https://fcm.googleapis.com/v1/projects/rp-test/messages:send');
    assert.equal(opts.headers.Authorization, 'Bearer ya29.token');
    assert.ok(opts.timeout > 0, 'a hung FCM call must not hang the job');
    assert.deepEqual(body.message.notification, { title: '2 deliveries today', body: 'Shop A, Shop B' });
  }

  // The Google token is kept for the next push.
  await push(['phoneA'], 'Low stock', null);
  assert.equal(post.mock.calls.filter(c => c.arguments[0].includes('oauth2')).length, 1);
  assert.deepEqual(post.mock.calls.at(-1).arguments[1].message.notification, { title: 'Low stock' });
});

test('returns only the tokens FCM no longer knows (404); a failed send keeps its token', async () => {
  config.firebase = key();
  mock.method(axios, 'post', async (url, body) => {
    if (url.includes('oauth2')) return google;
    const status = { gone: 404, busy: 503 }[body.message.token];
    if (status) throw Object.assign(new Error(`status ${status}`), { response: { status, data: { error: { status: 'X' } } } });
    return { data: {} };
  });
  assert.deepEqual(await push(['ok', 'gone', 'busy'], 'x'), ['gone']);
});

test('no key or no phones: nothing is sent', async () => {
  const post = mock.method(axios, 'post', async () => google);
  assert.deepEqual(await push(['phone'], 'x'), []);
  config.firebase = key();
  assert.deepEqual(await push([], 'x'), []);
  assert.equal(post.mock.callCount(), 0);
});
