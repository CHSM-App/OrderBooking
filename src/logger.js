// Structured logging. Pretty in development, JSON to stdout plus daily-rotated
// files (30 kept) in production, silent in tests. Every line written while a
// request is in flight carries its req_id / user_id / company_id via
// AsyncLocalStorage, so all lines of one request can be joined.
const { AsyncLocalStorage } = require('async_hooks');
const path = require('path');
const pino = require('pino');
const config = require('./config');

const als = new AsyncLocalStorage();

function transport() {
  if (config.isTest) return undefined;
  if (!config.isProd) return pino.transport({ target: 'pino-pretty', options: { messageKey: 'message' } });
  return pino.transport({
    targets: [
      { target: 'pino/file', options: { destination: 1 } },
      {
        target: 'pino-roll',
        options: { file: path.join(config.logDir, 'app'), frequency: 'daily', mkdir: true, limit: { count: 30 } },
      },
    ],
  });
}

const logger = pino({
  level: config.isTest ? 'silent' : process.env.LOG_LEVEL || 'info',
  messageKey: 'message', // what most aggregators read without extra config
  redact: {
    paths: ['req.headers.authorization', 'req.headers.cookie', 'res.headers["set-cookie"]',
      '*.password', '*.otp', '*.refreshToken', '*.refresh_token', '*.accessToken', '*.token'],
    censor: '[redacted]',
  },
  mixin() {
    return als.getStore() || {};
  },
}, transport());

// Logs the first occurrence of an error key, then at most one summary line per
// minute with the suppressed count — a DB outage must not flood the disk.
const throttled = new Map(); // ponytail: per-process; fine with one iisnode process
function errorOnce(key, obj, message) {
  const now = Date.now();
  const t = throttled.get(key);
  if (!t || now - t.since >= 60000) {
    if (t && t.suppressed) logger.error({ key, suppressed: t.suppressed }, `repeated error suppressed: ${key}`);
    throttled.set(key, { since: now, suppressed: 0 });
    logger.error(obj, message);
  } else {
    t.suppressed++;
  }
}

module.exports = { logger, als, errorOnce };
