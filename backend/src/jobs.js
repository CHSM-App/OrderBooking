// Scheduled jobs. ponytail: node-cron runs in-process, so it needs exactly one
// Node process (web.config: nodeProcessCountPerApplication=1); with more, each
// would run the job. Move to a single scheduler/queue before scaling out.
const cron = require('node-cron');
const { logger } = require('./logger');
const attendance = require('./services/attendance');
const { getPool } = require('./db');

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

  // Housekeeping: expired refresh tokens and stale OTP rows.
  cron.schedule('15 3 * * *', async () => {
    try {
      const pool = await getPool();
      await pool.request().query(`
        DELETE FROM dbo.refresh_tokens WHERE expires_at < DATEADD(DAY, -1, SYSUTCDATETIME());
        DELETE FROM order_book.otp_verification WHERE expires_at < DATEADD(DAY, -1, SYSUTCDATETIME());`);
    } catch (err) {
      logger.error({ err }, 'token cleanup failed');
    }
  }, { timezone: 'Asia/Kolkata' });
}

module.exports = { start };
