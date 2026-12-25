// Process entry point (web.config hands every request to this file via iisnode).
// The Express app itself lives in src/app.js so tests can load it without
// listening or starting jobs.
const config = require('./src/config');
const { logger } = require('./src/logger');

if (config.sentryDsn) {
  require('@sentry/node').init({ dsn: config.sentryDsn, environment: config.nodeEnv });
}

process.on('unhandledRejection', err => logger.error({ err }, 'unhandled promise rejection'));
// State is unknown after an uncaught exception: log, then exit so iisnode
// starts a clean process.
process.on('uncaughtException', err => {
  logger.fatal({ err }, 'uncaught exception, exiting');
  logger.flush(() => process.exit(1));
  setTimeout(() => process.exit(1), 1000).unref();
});

const app = require('./src/app');

app.listen(config.port, () => logger.info({ port: config.port }, 'listening'));
require('./src/jobs').start();
