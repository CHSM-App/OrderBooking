var express = require('express');
var router = express.Router();
require('dotenv').config();
const jwt = require('jsonwebtoken');
const bcrypt = require('bcrypt');
const rateLimit = require('express-rate-limit');

const IS_PROD = process.env.NODE_ENV === 'production';

function createAccessToken(payload) {
  // 30m so the panel doesn't log out mid-task; the token lives in an httpOnly
  // cookie so a longer window is not exposed to XSS.
  return jwt.sign(payload, process.env.JWT_SECRET_KEY, { expiresIn: '30m' });
}

// 🚧 Brute-force protection: max 5 attempts per IP per 15 minutes.
const loginLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 5,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, msg: 'Too many login attempts. Try again later.' },
});

// 🔐 Super Admin Login API
router.post('/login', loginLimiter, async function (req, res) {
  try {
    const { username, password } = req.body;

    if (!username || !password) {
      return res.status(400).json({ success: false, msg: 'Missing credentials' });
    }

    const usernameOk = username === process.env.SUPERADMIN_ID;

    // SUPERADMIN_PASSWORD_HASH is a bcrypt hash — never the plaintext password.
    // Always run bcrypt.compare (even on username mismatch) to avoid leaking
    // which field was wrong via response timing.
    const hash = process.env.SUPERADMIN_PASSWORD_HASH || '';
    const passwordOk = await bcrypt.compare(password, hash);

    if (usernameOk && passwordOk) {
      const accessToken = createAccessToken({ username, role: 'superadmin' });

      // Store the JWT in an httpOnly cookie so client-side JS (and any XSS)
      // cannot read it. Secure in production so it only travels over HTTPS.
      res.cookie('sa_token', accessToken, {
        httpOnly: true,
        secure: IS_PROD,
        sameSite: 'strict',
        maxAge: 30 * 60 * 1000,
        path: '/',
      });

      return res.json({ success: true });
    }

    return res.status(401).json({ success: false, msg: 'Invalid credentials' });
  } catch (err) {
    console.log(err);
    res.status(500).json({ success: false, error: 'Server error' });
  }
});

// 🚪 Logout — clears the auth cookie.
router.post('/logout', function (req, res) {
  res.clearCookie('sa_token', { path: '/' });
  return res.json({ success: true });
});

module.exports = router;
