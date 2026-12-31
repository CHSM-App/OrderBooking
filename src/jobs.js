// Scheduled jobs. ponytail: node-cron runs in-process, so it needs exactly one
// Node process (web.config: nodeProcessCountPerApplication=1); with more, each
// would run the job. Move to a single scheduler/queue before scaling out.
const cron = require('node-cron');
const { logger } = require('./logger');
const attendance = require('./services/attendance');
const { sql, getPool } = require('./db');
const { nowIst } = require('./lib/dates');
const { notify } = require('./lib/notify');

function start() {
  // Close check-ins still open at 15:30 India time (existing schedule).
  cron.schedule('30 15 * * *', async () => {
    try {
      const closed = await attendance.autoCheckoutAll();
      logger.info({ closed }, 'auto checkout done');
    } catch (err) {
      logger.error({ err }, 'auto checkout failed');
    }
  }, { timezone: 'Asia/Kolkata' });

  // 10:00 India time: tell each company's admins which SOs haven't checked in (Phase 7).
  cron.schedule('0 10 * * 1-6', async () => {
    try {
      const pool = await getPool();
      const r = await pool.request().query(`
        SELECT e.company_id, STRING_AGG(e.emp_name, ', ') AS names, COUNT(*) AS n
        FROM dbo.employee_login e
        WHERE e.role_id = 2 AND e.active_status = 0 AND e.emp_mobile IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM dbo.employee_checkin c WHERE c.emp_id = e.emp_id
                          AND CAST(c.checkIn AS DATE) = CAST(DATEADD(MINUTE, 330, SYSUTCDATETIME()) AS DATE))
        GROUP BY e.company_id`);
      for (const c of r.recordset) {
        await notify({ company_id: c.company_id, to: 'admin', type: 'attendance.missing',
          title: `${c.n} SO${c.n === 1 ? '' : 's'} not checked in by 10:00`, body: c.names });
      }
    } catch (err) {
      logger.error({ err }, 'attendance reminder failed');
    }
  }, { timezone: 'Asia/Kolkata' });

  // 09:00: one low-stock digest per company with stock on (Phase 7).
  cron.schedule('0 9 * * *', async () => {
    try {
      const pool = await getPool();
      const r = await pool.request().query(`
        SELECT p.company_id, COUNT(*) AS n, SUM(CASE WHEN ps.stock_qty < 0 THEN 1 ELSE 0 END) AS negative
        FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id
        JOIN order_book.company c ON c.company_id = p.company_id
        WHERE c.inventory_enabled = 1 AND ISNULL(p.is_active, 1) = 1 AND ps.stock_qty IS NOT NULL
          AND ps.stock_qty <= ISNULL(ps.low_stock_threshold, 0)
        GROUP BY p.company_id`);
      for (const c of r.recordset) {
        await notify({ company_id: c.company_id, to: 'admin', type: 'stock.low',
          title: `${c.n} item${c.n === 1 ? '' : 's'} low on stock`, body: c.negative ? `${c.negative} below zero (offline sales)` : null });
      }
    } catch (err) {
      logger.error({ err }, 'low-stock digest failed');
    }
  }, { timezone: 'Asia/Kolkata' });

  // 09:00: today's deliveries, pushed to each SO and the admins.
  cron.schedule('0 9 * * *', async () => {
    try {
      await deliveriesToday();
    } catch (err) {
      logger.error({ err }, 'deliveries-today reminder failed');
    }
  }, { timezone: 'Asia/Kolkata' });

  // Housekeeping: expired refresh tokens, stale OTP rows, old tracking pings.
  cron.schedule('15 3 * * *', async () => {
    try {
      const pool = await getPool();
      await pool.request().query(`
        DELETE FROM dbo.refresh_tokens WHERE expires_at < DATEADD(DAY, -1, SYSUTCDATETIME());
        DELETE FROM order_book.otp_verification WHERE expires_at < DATEADD(DAY, -1, SYSUTCDATETIME());
        -- Live-location history is kept 90 days (route distance is stored on the check-in).
        DELETE FROM dbo.employee_tracking WHERE created_at < DATEADD(DAY, -90, SYSUTCDATETIME());`);
    } catch (err) {
      logger.error({ err }, 'token cleanup failed');
    }
  }, { timezone: 'Asia/Kolkata' });
}

// 09:00: open orders to deliver today (IST), as an inbox row and a push. Each
// SO gets their own; the company's admins get the company's.
async function deliveriesToday() {
  const pool = await getPool();
  // Two plain GROUP BYs, not GROUPING SETS: SQL Server refuses STRING_AGG there.
  const r = await pool.request().input('today', sql.Date, nowIst().toISOString().slice(0, 10)).query(`
    WITH due AS (
      SELECT o.company_id, o.employee_id, CAST(ISNULL(s.shop_name, N'') AS NVARCHAR(MAX)) AS shop
      FROM order_book.orders o LEFT JOIN dbo.shop_details s ON s.shop_id = o.shop_id
      WHERE o.delivery_date = @today AND o.cancelled_at IS NULL AND ISNULL(o.is_delivered, 0) = 0)
    SELECT company_id, NULL AS employee_id, 1 AS company_wide, COUNT(*) AS n, STRING_AGG(shop, N', ') AS shops
    FROM due GROUP BY company_id
    UNION ALL
    SELECT company_id, employee_id, 0, COUNT(*), STRING_AGG(shop, N', ')
    FROM due WHERE employee_id IS NOT NULL GROUP BY company_id, employee_id`);
  for (const d of r.recordset) {
    await notify({ company_id: d.company_id, to: d.company_wide ? 'admin' : { kind: 'employee', id: d.employee_id },
      type: 'delivery.today', title: `${d.n} deliver${d.n === 1 ? 'y' : 'ies'} today`, body: d.shops });
  }
}

module.exports = { start, deliveriesToday };
