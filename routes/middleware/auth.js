// middleware/auth.js
const jwt = require('jsonwebtoken');
const dotenv = require('dotenv');
dotenv.config();

module.exports = function (req, res, next) {
  // Accept the token from either the httpOnly cookie (superadmin web panel) or
  // the Authorization header (Flutter mobile app). Cookie is preferred.
  let token = req.cookies && req.cookies.sa_token;

  if (!token) {
    const authHeader = req.header('Authorization');
    if (authHeader) {
      token = authHeader.split(' ')[1]; // "Bearer <token>"
    }
  }

  if (!token) {
    return res.status(401).json({ msg: 'No token, access denied' });
  }

  try {
    const decoded = jwt.verify(token, process.env.JWT_SECRET_KEY);
    req.user = decoded; // Attach decoded token data (like user_id)
    return next();
  } catch (err) {
    console.error('JWT verification failed:', err.message);
    return res.status(401).json({ msg: 'Token is not valid' });
  }
};
