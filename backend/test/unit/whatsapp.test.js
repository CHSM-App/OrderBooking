// OTP delivery through the Meta WhatsApp Cloud API (axios stubbed: no network).
const { describe, test, beforeEach, afterEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const axios = require('axios');
const config = require('../../src/config');
const { sendWhatsAppOtp } = require('../../src/services/auth');

const WA = { token: 'EAAG-secret-token', phoneNumberId: '123456789012345', template: 'retailpulse_otp', language: 'en_US', apiVersion: 'v23.0' };

// An AxiosError-like rejection, including the request config that holds the token.
const metaError = (status, error) => Object.assign(new Error(`Request failed with status code ${status}`), {
  response: { status, data: { error } },
  config: { headers: { Authorization: `Bearer ${WA.token}` } },
});

describe('sendWhatsAppOtp (Meta Cloud API)', () => {
  let saved;
  beforeEach(() => {
    saved = config.whatsapp;
    config.whatsapp = { ...WA };
  });
  afterEach(() => {
    config.whatsapp = saved;
    mock.restoreAll();
  });

  test('posts the authentication template to the phone number id, with the code in body and button', async () => {
    const post = mock.method(axios, 'post', async () => ({ data: { messages: [{ id: 'wamid.ABC' }] } }));
    assert.equal(await sendWhatsAppOtp('9876543210', '482913'), 'wamid.ABC');

    assert.equal(post.mock.callCount(), 1);
    const [url, body, opts] = post.mock.calls[0].arguments;
    assert.equal(url, 'https://graph.facebook.com/v23.0/123456789012345/messages');
    assert.equal(opts.headers.Authorization, `Bearer ${WA.token}`);
    assert.ok(opts.timeout > 0, 'a hung Meta call must not hang the request');
    assert.deepEqual(body, {
      messaging_product: 'whatsapp',
      recipient_type: 'individual',
      to: '919876543210',
      type: 'template',
      template: {
        name: 'retailpulse_otp',
        language: { code: 'en_US' },
        components: [
          { type: 'body', parameters: [{ type: 'text', text: '482913' }] },
          { type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: '482913' }] },
        ],
      },
    });
  });

  test('uses the configured template language and API version', async () => {
    config.whatsapp = { ...WA, language: 'en', apiVersion: 'v24.0' };
    const post = mock.method(axios, 'post', async () => ({ data: { messages: [{ id: 'x' }] } }));
    await sendWhatsAppOtp('9876543210', '111111');
    const [url, body] = post.mock.calls[0].arguments;
    assert.match(url, /\/v24\.0\//);
    assert.deepEqual(body.template.language, { code: 'en' });
  });

  test('a template with a second body variable gets WHATSAPP_OTP_PURPOSE as {{2}}; the button still gets only the code', async () => {
    config.whatsapp = { ...WA, purpose: 'RetailPulse login' };
    const post = mock.method(axios, 'post', async () => ({ data: { messages: [{ id: 'x' }] } }));
    await sendWhatsAppOtp('9876543210', '482913');
    const [body, button] = post.mock.calls[0].arguments[1].template.components;
    assert.deepEqual(body.parameters, [{ type: 'text', text: '482913' }, { type: 'text', text: 'RetailPulse login' }]);
    assert.deepEqual(button.parameters, [{ type: 'text', text: '482913' }]);
  });

  for (const missing of ['token', 'phoneNumberId', 'template']) {
    test(`refuses to call Meta when ${missing} is not configured`, async () => {
      config.whatsapp = { ...WA, [missing]: undefined };
      const post = mock.method(axios, 'post', async () => ({ data: {} }));
      await assert.rejects(sendWhatsAppOtp('9876543210', '111111'), /WhatsApp is not configured/);
      assert.equal(post.mock.callCount(), 0);
    });
  }

  test("a Meta rejection reports Meta's reason and code, never the access token", async () => {
    mock.method(axios, 'post', async () => {
      throw metaError(400, { message: '(#132001) Template name does not exist in the translation', code: 132001, fbtrace_id: 'AbC' });
    });
    const err = await sendWhatsAppOtp('9876543210', '111111').catch(e => e);
    assert.match(err.message, /WhatsApp API 400: \(#132001\) Template name does not exist/);
    assert.match(err.message, /code 132001/);
    assert.match(err.message, /fbtrace AbC/);
    assert.equal(err.config, undefined, 'request config (with the token) must not travel with the error');
    assert.ok(!JSON.stringify({ ...err, message: err.message }).includes(WA.token));
  });

  test('an expired token (401, code 190 / subcode) is reported as such', async () => {
    mock.method(axios, 'post', async () => {
      throw metaError(401, { message: 'Error validating access token: Session has expired', code: 190, error_subcode: 463, fbtrace_id: 'T' });
    });
    await assert.rejects(sendWhatsAppOtp('9876543210', '111111'), /401: Error validating access token.*code 190\/463/);
  });

  test('a network failure is reported without a response', async () => {
    mock.method(axios, 'post', async () => {
      throw Object.assign(new Error('timeout of 10000ms exceeded'), { code: 'ECONNABORTED', config: { headers: { Authorization: 'x' } } });
    });
    await assert.rejects(sendWhatsAppOtp('9876543210', '111111'), /WhatsApp API unreachable: ECONNABORTED/);
  });

  test('a 200 without a message id is treated as not sent', async () => {
    mock.method(axios, 'post', async () => ({ data: { messaging_product: 'whatsapp' } }));
    await assert.rejects(sendWhatsAppOtp('9876543210', '111111'), /no message id/);
  });

  test("Meta's error_data.details (which parameter is wrong) is in the error", async () => {
    mock.method(axios, 'post', async () => {
      throw metaError(400, { message: '(#132018) There’s an issue with the parameters in your template', code: 132018, fbtrace_id: 'f',
        error_data: { details: 'body: Parameter at index 1 exceeds the parameter length limit 15' } });
    });
    await assert.rejects(sendWhatsAppOtp('9876543210', '111111'), /template - body: Parameter at index 1 exceeds the parameter length limit 15 \(code 132018/);
  });
});

describe('config: WhatsApp settings', () => {
  const KEYS = ['NODE_ENV', 'WHATSAPP_ACCESS_TOKEN', 'WHATSAPP_PHONE_NUMBER_ID', 'WHATSAPP_OTP_TEMPLATE', 'WHATSAPP_OTP_TEMPLATE_LANG', 'WHATSAPP_API_VERSION', 'WHATSAPP_OTP_PURPOSE'];
  let saved;
  beforeEach(() => { saved = Object.fromEntries(KEYS.map(k => [k, process.env[k]])); });
  afterEach(() => {
    for (const k of KEYS) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
  });

  test('production requires all three WhatsApp values', () => {
    process.env.NODE_ENV = 'production';
    for (const k of ['WHATSAPP_ACCESS_TOKEN', 'WHATSAPP_PHONE_NUMBER_ID', 'WHATSAPP_OTP_TEMPLATE']) delete process.env[k];
    const { problems } = config.load();
    for (const k of ['WHATSAPP_ACCESS_TOKEN', 'WHATSAPP_PHONE_NUMBER_ID', 'WHATSAPP_OTP_TEMPLATE']) {
      assert.ok(problems.includes(`${k} is missing`), k);
    }
  });

  test('development warns that OTPs cannot be sent', () => {
    process.env.NODE_ENV = 'development';
    delete process.env.WHATSAPP_ACCESS_TOKEN;
    assert.ok(config.load().problems.some(p => p.startsWith('OTPs cannot be sent')));
  });

  test('the phone number itself is rejected where the Phone number ID belongs', () => {
    process.env.WHATSAPP_PHONE_NUMBER_ID = '+91 98765 43210';
    assert.ok(config.load().problems.some(p => p.startsWith('WHATSAPP_PHONE_NUMBER_ID must be the numeric')));
    process.env.WHATSAPP_PHONE_NUMBER_ID = '1476589855535808';
    assert.ok(!config.load().problems.some(p => p.startsWith('WHATSAPP_PHONE_NUMBER_ID')), 'a real numeric id is accepted');
  });

  test('WHATSAPP_OTP_PURPOSE over 15 characters is flagged (Meta rejects it with 132018)', () => {
    process.env.WHATSAPP_OTP_PURPOSE = 'RetailPulse login';
    assert.ok(config.load().problems.includes('WHATSAPP_OTP_PURPOSE must be at most 15 characters (Meta limit)'));
    process.env.WHATSAPP_OTP_PURPOSE = 'RetailPulse';
    assert.ok(!config.load().problems.some(p => p.startsWith('WHATSAPP_OTP_PURPOSE')));
  });

  test('defaults: en_US template language, v23.0 API', () => {
    process.env.NODE_ENV = 'test';
    delete process.env.WHATSAPP_OTP_TEMPLATE_LANG;
    delete process.env.WHATSAPP_API_VERSION;
    const { whatsapp } = config.load().config;
    assert.equal(whatsapp.language, 'en_US');
    assert.equal(whatsapp.apiVersion, 'v23.0');
  });
});
