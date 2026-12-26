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

// A search term as a LIKE '%term%' parameter, its wildcards taken literally;
// null for no search.
const contains = s => (s ? `%${s.replace(/[%_[]/g, '[$&]')}%` : null);

// Inserts rows in one statement per ~2000 parameters (SQL Server's limit is
// 2100) instead of one round trip per row. columns: [[name, sqlType], ...];
// rows: arrays in column order. With outputCol, returns that column of the
// inserted rows in row order: INSERT ... SELECT ... ORDER BY assigns
// identity values in that order (rows are numbered n for it).
async function insertRows(requester, table, columns, rows, outputCol) {
  const names = columns.map(([name]) => name).join(', ');
  const per = Math.max(1, Math.floor(2000 / columns.length));
  const out = [];
  for (let at = 0; at < rows.length; at += per) {
    const req = requester.request();
    const values = rows.slice(at, at + per).map((row, r) => `(${r}, ${columns.map(([, type], c) => {
      req.input(`p${r}_${c}`, type, row[c]);
      return `@p${r}_${c}`;
    }).join(', ')})`);
    const res = await req.query(`INSERT INTO ${table} (${names}) ${outputCol ? `OUTPUT inserted.${outputCol}` : ''}
      SELECT ${names} FROM (VALUES ${values.join(', ')}) v (n, ${names}) ORDER BY n`);
    if (outputCol) out.push(...res.recordset.map(x => x[outputCol]).sort((a, b) => a - b));
  }
  return out;
}

module.exports = { sql, getPool, withTransaction, close, contains, insertRows };
