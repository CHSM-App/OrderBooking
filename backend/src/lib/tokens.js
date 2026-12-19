// Token helpers.
// - App access token: HS256 with JWT_SECRET_KEY, no `typ` claim, 1 h.
// - Typed tokens (superadmin panel, signup after OTP): signed with a key
//   derived per kind via HMAC from the main secret AND carry `typ`.
//   Both guards stay: a derived key stops cross-use even if a check is
//   forgotten, and rejecting any `typ` on the app path stops cross-use even if
//   keys were ever shared.
// - Refresh token: opaque random string; only its SHA-256 is stored.
const crypto = require('crypto');
const jwt = require('jsonwebtoken');
const config = require('../config');

const ACCESS_TTL = '1h';
const REFRESH_TTL_MS = 30 * 24 * 3600 * 1000;
const ALG = { algorithms: ['HS256'] };

const deriveKey = purpose => crypto.createHmac('sha256', config.jwtSecret).update(`retailpulse:${purpose}`).digest();

function signAccess({ kind, id, role_id, company_id }) {
  return jwt.sign({ kind, uid: id, role_id, company_id }, config.jwtSecret, { algorithm: 'HS256', expiresIn: ACCESS_TTL });
}

function verifyAccess(token) {
  const p = jwt.verify(token, config.jwtSecret, ALG);
  if (p.typ !== undefined) throw new Error('typed token used as access token');
  if (!['admin', 'employee'].includes(p.kind) || !Number.isInteger(p.uid)) throw new Error('malformed access token');
  return p;
}

const signTyped = (typ, payload, expiresIn) =>
  jwt.sign({ ...payload, typ }, deriveKey(typ), { algorithm: 'HS256', expiresIn });

function verifyTyped(typ, token) {
  const p = jwt.verify(token, deriveKey(typ), ALG);
  if (p.typ !== typ) throw new Error('wrong token type');
  return p;
}

const newRefreshToken = () => crypto.randomBytes(48).toString('base64url');
const hashToken = token => crypto.createHash('sha256').update(String(token)).digest('hex');

module.exports = { ACCESS_TTL, REFRESH_TTL_MS, signAccess, verifyAccess, signTyped, verifyTyped, newRefreshToken, hashToken };
