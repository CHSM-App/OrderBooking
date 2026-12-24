// Express app. Middleware order is deliberate:
// security headers -> request context/logging -> static files -> CORS ->
// body parsers (small default limit) -> health (own limiter) -> global
// limiter -> /api routes -> JSON 404 / error handler -> page 404.
const path = require('path');
const express = require('express');
const cors = require('cors');
const cookieParser = require('cookie-parser');
const config = require('./config');
const http = require('./middleware/http');
const limits = require('./middleware/limits');
const { requireAuth } = require('./middleware/auth');
const { getPool } = require('./db');

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', config.trustProxy);

app.use(http.securityHeaders);
app.use(http.requestContext);
app.use(http.requestLogger);

// Landing page build + superadmin panel (public/), and the legal pages that
// Play Store listings link to at their historic URLs.
const PUBLIC_DIR = path.join(__dirname, '..', 'public');
app.use(express.static(PUBLIC_DIR, { index: 'index.html' }));
app.get('/login/privacy', (req, res) => res.sendFile(path.join(__dirname, 'pages', 'privacy.html')));
app.get('/login/delete', (req, res) => res.sendFile(path.join(__dirname, 'pages', 'deleteAc.html')));

// Browsers only: the Flutter app sends no Origin header and is unaffected.
// credentials: the superadmin panel sends its httpOnly cookie.
app.use(cors({
  origin(origin, cb) {
    cb(null, !origin || config.corsOrigins.includes(origin));
  },
  credentials: true,
}));
app.use(cookieParser());
app.use(express.json({ limit: '100kb' }));

app.get('/api/health', limits.health, async (req, res) => {
  try {
    const pool = await getPool();
    await pool.request().query('SELECT 1 AS ok');
    res.json({ status: 'ok', db: { size: pool.size, available: pool.available, pending: pool.pending } });
  } catch {
    res.status(503).json({ status: 'degraded', error: 'Database unavailable' });
  }
});

app.use('/api', limits.global);
app.use('/api/auth', require('./routes/auth'));
app.use('/api/superadmin', require('./routes/superadmin'));
// Everything below needs a signed-in app user.
app.use('/api', requireAuth);
app.use('/api/admins', require('./routes/admins'));
app.use('/api/employees', require('./routes/employees'));
app.use('/api/attendance', require('./routes/attendance'));
app.use('/api/visits', require('./routes/visits'));
app.use('/api/regions', require('./routes/regions'));
app.use('/api/shops', require('./routes/shops'));
app.use('/api/products', require('./routes/products'));
app.use('/api/orders', require('./routes/orders'));
app.use('/api/settings', require('./routes/settings'));
app.use('/api/files', require('./routes/files'));

app.use('/api', http.apiNotFound);
app.use(http.errorHandler);
app.use(http.pageNotFound);

module.exports = app;
