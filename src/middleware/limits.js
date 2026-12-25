// Rate limiters per purpose (not one blanket limit).
// Signed-in traffic is keyed by user, so a shop's staff behind one IP do not
// share a budget; anonymous traffic by IP (IPv6 grouped to a /56 by
// ipKeyGenerator). Responses carry Retry-After and a readable error.
// ponytail: in-memory stores assume one Node process (web.config sets
// nodeProcessCountPerApplication=1). Move to a shared store (Redis) before
// running more than one process or server.
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const config = require('../config');
const { verifyAccess } = require('../lib/tokens');

const ipKey = req => ipKeyGenerator(req.ip || '0.0.0.0');

// Before requireAuth has run: bucket by verified user id when a valid token
// is present (cheap HMAC check), otherwise by IP.
function userOrIpKey(req) {
  if (req.user) return `u:${req.user.kind}:${req.user.id}`;
  const m = /^Bearer\s+(\S+)$/i.exec(req.get('authorization') || '');
  if (m) {
    try {
      const p = verifyAccess(m[1]);
      return `u:${p.kind}:${p.uid}`;
    } catch { /* fall through to IP */ }
  }
  return `ip:${ipKey(req)}`;
}

const limiter = (windowMs, limit, message, keyGenerator = ipKey) => rateLimit({
  windowMs,
  limit,
  keyGenerator,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  skip: () => config.isTest && !process.env.TEST_RATE_LIMITS,
  handler: (req, res, next, opts) => {
    res.status(opts.statusCode).json({ error: message, code: 'RATE_LIMITED' });
  },
});

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

// Normalised 10-digit number, so "+91 98..." and "98..." share one budget.
const phoneKey = req => `p:${String((req.body && req.body.mobile_no) || '').replace(/\D/g, '').slice(-10)}`;

module.exports = {
  // Backstop against runaway client loops — far above real use; never
  // throttles a salesperson mid-order.
  global: limiter(MIN, 600, 'Too many requests. Please slow down.', userOrIpKey),
  // Own budget so a throttled client can still see that the server is up.
  health: limiter(MIN, 60, 'Too many health checks.'),
  otpSendIp: limiter(15 * MIN, 10, 'Too many OTP requests. Try again later.'),
  // Paid WhatsApp messages: cap per phone per day.
  otpSendPhone: limiter(DAY, 8, 'Too many OTP requests for this number today.', phoneKey),
  otpVerify: limiter(15 * MIN, 20, 'Too many attempts. Try again later.'),
  register: limiter(HOUR, 5, 'Too many sign-ups from this network. Try again later.'),
  refresh: limiter(15 * MIN, 60, 'Too many session refreshes. Try again later.'),
  superadminLogin: limiter(15 * MIN, 5, 'Too many login attempts. Try again later.'),
  upload: limiter(15 * MIN, 30, 'Too many uploads. Try again later.', userOrIpKey),
  // Shared invoice links: a shop opening a few documents, not someone guessing tokens.
  publicDoc: limiter(15 * MIN, 60, 'Too many requests. Try again later.'),
  // The shop's ordering link: codes per link per day (paid WhatsApp messages),
  // and a signed-in shop browsing and ordering.
  portalOtp: limiter(DAY, 8, 'Too many codes for this link today. Try again tomorrow.',
    req => `t:${String((req.body && req.body.token) || '').slice(0, 16)}`),
  portal: limiter(15 * MIN, 300, 'Too many requests. Please slow down.'),
  // Each check-out calls the paid Google Directions API.
  checkout: limiter(HOUR, 10, 'Too many check-outs. Try again later.', userOrIpKey),
  // One point per 5 minutes is 12/hour; the headroom covers offline catch-up.
  track: limiter(HOUR, 120, 'Too many location updates.', userOrIpKey),
};
