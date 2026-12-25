// The one MSSQL pool. Imported by the server, the migration runner and tests —
// never copy the connection config elsewhere.
const sql = require('mssql');
const config = require('./config');

let pool = null;
let connecting = null;

// Concurrent callers share one in-flight connect; a failed attempt is dropped
// so the next call retries instead of staying failed forever.
async function getPool() {
  if (pool && pool.connected) return pool;
  if (!connecting) {
    const stale = pool;
    pool = null;
    if (stale) stale.close().catch(() => {});
    connecting = new sql.ConnectionPool(config.db).connect()
      .then(p => {
        pool = p;
        p.on('error', err => require('./logger').logger.error({ err }, 'db pool error'));
        return p;
      })
      .finally(() => { connecting = null; });
  }
  return connecting;
}

// Runs fn(tx) inside a transaction; commits on success, rolls back on any error
// and rethrows. Side effects (audit, messaging) belong after this resolves.
async function withTransaction(fn) {
  const tx = new sql.Transaction(await getPool());
  await tx.begin();
  try {
    const result = await fn(tx);
    await tx.commit();
    return result;
  } catch (err) {
    try { await tx.rollback(); } catch { /* already aborted by the server */ }
    throw err;
  }
}

async function close() {
  if (pool) await pool.close();
  pool = null;
}

module.exports = { sql, getPool, withTransaction, close };
