// Input validation at the trust boundary. Each check returns an error string
// or null, so a route chains them:  assert(str(b.name, 'name', { max: 50 }), int(...))
// Text limits match the column sizes in db/migrations (the driver would
// otherwise truncate or fail with an opaque error).
// The app validates the same fields in its forms; when a rule here changes,
// update the matching form validator in frontend/lib/screens.
const { badRequest } = require('./errors');

const isBlank = v => v === undefined || v === null || (typeof v === 'string' && v.trim() === '');

function str(v, name, { max, required = false, pattern, patternMsg } = {}) {
  if (isBlank(v)) return required ? `${name} is required` : null;
  if (typeof v !== 'string') return `${name} must be text`;
  if (max && v.length > max) return `${name} must be at most ${max} characters`;
  if (pattern && !pattern.test(v)) return patternMsg || `${name} is invalid`;
  return null;
}

function num(v, name, { required = false, min, max, decimals } = {}) {
  if (isBlank(v)) return required ? `${name} is required` : null;
  const n = typeof v === 'string' ? Number(v) : v;
  if (typeof n !== 'number' || !Number.isFinite(n)) return `${name} must be a number`;
  if (min !== undefined && n < min) return `${name} must be at least ${min}`;
  if (max !== undefined && n > max) return `${name} must be at most ${max}`;
  if (decimals !== undefined && Math.abs(Math.round(n * 10 ** decimals) - n * 10 ** decimals) > 1e-6) {
    return `${name} allows at most ${decimals} decimal places`;
  }
  return null;
}

function int(v, name, opts = {}) {
  const e = num(v, name, opts);
  if (e || isBlank(v)) return e;
  return Number.isInteger(Number(v)) ? null : `${name} must be a whole number`;
}

const oneOf = (v, name, allowed, { required = false } = {}) =>
  isBlank(v) ? (required ? `${name} is required` : null)
    : allowed.includes(typeof allowed[0] === 'number' ? Number(v) : v) ? null : `${name} must be one of ${allowed.join(', ')}`;

function arr(v, name, { min = 0, max } = {}) {
  if (!Array.isArray(v)) return `${name} must be a list`;
  if (v.length < min) return min === 1 ? `${name} cannot be empty` : `${name} needs at least ${min} entries`;
  if (max && v.length > max) return `${name} can have at most ${max} entries`;
  return null;
}

// DECIMAL(10,2): 8 integer digits, 2 decimals.
const money = (v, name, opts = {}) => num(v, name, { min: 0, max: 99999999.99, decimals: 2, ...opts });
const lat = (v, name = 'latitude', opts = {}) => num(v, name, { min: -90, max: 90, ...opts });
const lng = (v, name = 'longitude', opts = {}) => num(v, name, { min: -180, max: 180, ...opts });
// Indian mobile, 10 digits, no country code (what the app sends and stores).
const mobile = (v, name = 'mobile_no', opts = {}) =>
  str(v, name, { pattern: /^[6-9]\d{9}$/, patternMsg: `${name} must be a 10-digit mobile number`, ...opts });
const email = (v, name = 'email', opts = {}) =>
  str(v, name, { max: 50, pattern: /^[^\s@]+@[^\s@]+\.[^\s@]+$/, patternMsg: `${name} is not a valid email`, ...opts });
// Offline client ids (UUIDs, "srv-12"): a safe charset and length.
const clientId = (v, name, opts = {}) =>
  str(v, name, { max: 64, pattern: /^[\w-]{1,64}$/, ...opts });
const id = (v, name, opts = {}) => int(v, name, { min: 1, max: 2147483647, ...opts });

// Throws 400 with the first error, if any.
function assert(...errors) {
  const first = errors.find(Boolean);
  if (first) throw badRequest(first);
}

// Route params arrive as strings: parse a positive int id or 400.
function idParam(v, name = 'id') {
  assert(id(v, name, { required: true }));
  return Number(v);
}

const blankToNull = v => (isBlank(v) ? null : typeof v === 'string' ? v.trim() : v);

// A name as stored: trimmed, each word's first letter capital, the rest as
// typed ("abc traders" -> "Abc Traders", "ABC" stays). Blank -> null.
const titleCase = v => (isBlank(v) ? null : String(v).trim().replace(/(^|\s)(\p{Ll})/gu, (_, sp, c) => sp + c.toUpperCase()));

module.exports = {
  str, num, int, oneOf, arr, money, lat, lng, mobile, email, clientId, id, assert, idParam, blankToNull, titleCase, isBlank,
};
