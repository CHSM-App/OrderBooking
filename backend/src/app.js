// Express app. Middleware order is deliberate:
// security headers -> request context/logging -> compression -> static files -> CORS ->
// body parsers (small default limit) -> health (own limiter) -> global
// limiter -> /api routes -> JSON 404 / error handler -> page 404.
const path = require('path');
const express = require('express');
const cors = require('cors');
const cookieParser = require('cookie-parser');
const config = require('./config');
const http = require('./middleware/http');
const limits = require('./middleware/limits');
const { requireAuth, requireRole } = require('./middleware/auth');
const { getPool } = require('./db');

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', config.trustProxy);

app.use(http.securityHeaders);
app.use(http.requestContext);
app.use(http.requestLogger);
// gzip responses (the invoice and order lists run to hundreds of KB). The live
// feed (GET /api/events) sends Cache-Control: no-transform, which this skips.
app.use(require('compression')());

// Landing page build + superadmin panel (public/), and the legal pages that
// Play Store listings link to at their historic URLs.
const PUBLIC_DIR = path.join(__dirname, '..', 'public');
app.use(express.static(PUBLIC_DIR, { index: 'index.html' }));
app.get('/login/privacy', (req, res) => res.sendFile(path.join(__dirname, 'pages', 'privacy.html')));
app.get('/login/delete', (req, res) => res.sendFile(path.join(__dirname, 'pages', 'deleteAc.html')));
// Shared document links (/i/:token): public, keyed by a random token.
app.use(require('./routes/publicDocs'));

// Browsers only: the Flutter app sends no Origin header and is unaffected.
// credentials: the superadmin panel sends its httpOnly cookie.
app.use(cors({
  origin(origin, cb) {
    cb(null, !origin || config.corsOrigins.includes(origin));
  },
  credentials: true,
}));
app.use(cookieParser());
// The GSTR-2B upload (a portal file, up to a few MB) has its own parser in routes/reports.js.
const jsonBody = express.json({ limit: '100kb' });
app.use((req, res, next) => (req.path === '/api/gst/gstr2b' ? next() : jsonBody(req, res, next)));

app.get('/api/health', limits.health, async (req, res) => {
  try {
    const pool = await getPool();
    await pool.request().query('SELECT 1 AS ok');
    res.json({ status: 'ok', db: { size: pool.size, available: pool.available, pending: pool.pending } });
  } catch (err) {
    req.log.error({ err }, 'health: database unavailable');
    res.status(503).json({ status: 'degraded', error: 'Database unavailable' });
  }
});

app.use('/api', limits.global);
app.use('/api/auth', require('./routes/auth'));
app.use('/api/superadmin', require('./routes/superadmin'));
// The shop's ordering link: its own session tokens, not the app's.
app.use('/api/portal', require('./routes/portal'));
// The app's update gate (public: checked before sign-in).
app.get('/api/app/version', (req, res) => res.json(config.app));
// Everything below needs a signed-in app user.
app.use('/api', requireAuth);
app.use('/api/admins', require('./routes/admins'));
app.use('/api/account', require('./routes/account'));
app.use('/api', require('./routes/notifications')); // /api/notifications, /api/events
app.use('/api/employees', require('./routes/employees'));
app.use('/api/attendance', require('./routes/attendance'));
app.use('/api/staff', requireRole('admin'), require('./routes/staff')); // staff without the app (migration 036)
app.use('/api/visits', require('./routes/visits'));
app.use('/api/regions', require('./routes/regions'));
app.use('/api', require('./routes/ledger')); // /api/shops/:id/ledger, /api/outstanding
app.use('/api', require('./routes/portalOrders')); // /api/shops/:id/portal-link, /api/portal-orders
app.use('/api/shops', require('./routes/shops'));
app.use('/api/products', require('./routes/products'));
app.use('/api/orders', require('./routes/orders'));
app.use('/api/quotations', require('./routes/quotations'));
// Phase 9: beats, targets, schemes, dispatch.
app.use('/api/beats', require('./routes/beats'));
app.use('/api/targets', require('./routes/targets'));
app.use('/api/schemes', require('./routes/schemes'));
app.use('/api/dispatches', require('./routes/dispatch'));
app.use('/api/settings', require('./routes/settings'));
app.use('/api/price-lists', require('./routes/priceLists'));
app.use('/api/invoices', require('./routes/invoices'));
app.use('/api/receipts', require('./routes/receipts'));
app.use('/api/credit-notes', require('./routes/creditNotes'));
app.use('/api/stock', requireRole('admin'), require('./routes/stock'));
app.use('/api/van-stock', require('./routes/vanStock')); // admin per route; a field user reads and moves their own van
app.use('/api/purchases', requireRole('admin'), require('./routes/purchases'));
app.use('/api/expenses', require('./routes/expenses'));
app.use('/api/daily-expenses', require('./routes/dailyExpenses'));
app.use('/api', require('./routes/reports')); // /api/reports/*, /api/gst/*, /api/audit (admin, per route)
app.use('/api/files', require('./routes/files'));

app.use('/api', http.apiNotFound);
app.use(http.errorHandler);
app.use(http.pageNotFound);

module.exports = app;
