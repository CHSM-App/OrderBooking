// HTTP plumbing: security headers, request context/logging, errors, 404s.
const crypto = require('crypto');
const path = require('path');
const pinoHttp = require('pino-http');
const multer = require('multer');
const config = require('../config');
const { logger, als, errorOnce } = require('../logger');
const { HttpError } = require('../lib/errors');

// Strict CSP is possible because the superadmin panel and landing page load
// scripts from files only (no inline <script> or on*= handlers).
const CSP = [
  "default-src 'self'",
  "script-src 'self'",
  "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
  "font-src 'self' https://fonts.gstatic.com",
  "img-src 'self' data: https:",
  "connect-src 'self'",
  "frame-ancestors 'self'",
  "base-uri 'self'",
  "form-action 'self'",
].join('; ');

function securityHeaders(req, res, next) {
  res.set({
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'SAMEORIGIN',
    'Referrer-Policy': 'strict-origin-when-cross-origin',
    'Content-Security-Policy': CSP,
  });
  if (config.isProd) res.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  next();
}

const REQ_ID_RE = /^[\w-]{1,64}$/;

// Every log line during a request carries req_id (and user/company once
// authenticated) via AsyncLocalStorage.
function requestContext(req, res, next) {
  const incoming = req.get('x-request-id');
  req.id = incoming && REQ_ID_RE.test(incoming) ? incoming : crypto.randomUUID();
  res.set('X-Request-Id', req.id);
  als.run({ req_id: req.id }, next);
}

const requestLogger = pinoHttp({
  logger,
  genReqId: req => req.id,
  autoLogging: { ignore: req => req.url === '/api/health' },
  customLogLevel: (req, res, err) => (err || res.statusCode >= 500 ? 'error' : res.statusCode >= 400 ? 'warn' : 'info'),
  customProps: req => (req.user ? { user_id: req.user.id, company_id: req.user.company_id } : {}),
  serializers: {
    req: req => ({ method: req.method, url: req.url }),
    res: res => ({ statusCode: res.statusCode }),
  },
});

// JSON errors for the API. Only HttpError messages reach the client; anything
// else is logged and answered with a generic 500.
function errorHandler(err, req, res, next) {
  if (err instanceof multer.MulterError) {
    const status = err.code === 'LIMIT_FILE_SIZE' ? 413 : 400;
    return res.status(status).json({ error: err.code === 'LIMIT_FILE_SIZE' ? 'File is too large (max 5 MB)' : 'Invalid upload' });
  }
  if (err.type === 'entity.too.large') return res.status(413).json({ error: 'Request body is too large' });
  if (err.type === 'entity.parse.failed') return res.status(400).json({ error: 'Malformed JSON body' });
  if (err instanceof HttpError) {
    if (err.status === 503) errorOnce(`http-503:${err.message}`, { err }, err.message);
    if (err.retryAfter) res.set('Retry-After', String(err.retryAfter));
    return res.status(err.status).json({ error: err.message, ...(err.code && { code: err.code }), ...(err.details && { details: err.details }) });
  }
  req.log ? req.log.error({ err }, 'unhandled error') : logger.error({ err }, 'unhandled error');
  if (config.sentryDsn) require('@sentry/node').captureException(err);
  return res.status(500).json({ error: 'Something went wrong. Please try again.' });
}

const apiNotFound = (req, res) => res.status(404).json({ error: 'Not found' });

// Page paths get a real 404 page with status 404 — never index.html with 200.
const pageNotFound = (req, res) => res.status(404).sendFile(path.join(__dirname, '..', '..', 'public', '404.html'));

module.exports = { securityHeaders, requestContext, requestLogger, errorHandler, apiNotFound, pageNotFound };
