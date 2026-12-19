#!/usr/bin/env node
// Migration runner — the only way the schema changes.
//
//   node scripts/migrate.js status
//   node scripts/migrate.js up [version]            apply pending (up to version)
//   node scripts/migrate.js up --mark-applied 000   record without running (existing DBs)
//   node scripts/migrate.js down [version]          bare: roll back the last one;
//                                                   with version: roll back it and everything after
//   node scripts/migrate.js create <short_name>     scaffold NNN_name.sql + rollback
//
// Each migration runs in one transaction together with its schema_migrations
// row, so it is recorded only if all of it succeeded.
const fs = require('fs');
const path = require('path');

const DIR = path.join(__dirname, '..', 'db', 'migrations');
const FILE_RE = /^(\d{3})_([a-z0-9_]+?)(_rollback)?\.sql$/;

function listMigrations() {
  const byVersion = new Map();
  for (const f of fs.readdirSync(DIR)) {
    const m = FILE_RE.exec(f);
    if (!m) continue;
    const [, version, name, rollback] = m;
    const entry = byVersion.get(version) || { version, name };
    entry[rollback ? 'down' : 'up'] = path.join(DIR, f);
    byVersion.set(version, entry);
  }
  const all = [...byVersion.values()].sort((a, b) => a.version.localeCompare(b.version));
  for (const m of all) {
    if (!m.up || !m.down) throw new Error(`Migration ${m.version}_${m.name} needs both the forward and the _rollback file`);
  }
  return all;
}

// T-SQL batch separator. Not a SQL statement: the client must split on it.
const splitBatches = sqlText => sqlText.split(/^\s*GO\s*;?\s*$/im).map(b => b.trim()).filter(Boolean);

async function ensureTable(pool) {
  await pool.request().batch(`
    IF OBJECT_ID('dbo.schema_migrations') IS NULL
    CREATE TABLE dbo.schema_migrations (
        version    NVARCHAR(10)  NOT NULL CONSTRAINT PK_schema_migrations PRIMARY KEY,
        name       NVARCHAR(200) NOT NULL,
        applied_at DATETIME2     NOT NULL CONSTRAINT DF_schema_migrations_applied_at DEFAULT SYSUTCDATETIME(),
        applied_by NVARCHAR(128) NOT NULL CONSTRAINT DF_schema_migrations_applied_by DEFAULT SUSER_SNAME()
    );`);
}

async function appliedVersions(pool) {
  const r = await pool.request().query('SELECT version FROM dbo.schema_migrations');
  return new Set(r.recordset.map(row => row.version));
}

async function runFile(sql, pool, file, after) {
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    for (const batch of splitBatches(fs.readFileSync(file, 'utf8'))) {
      await new sql.Request(tx).batch(batch);
    }
    await after(new sql.Request(tx));
    await tx.commit();
  } catch (err) {
    try { await tx.rollback(); } catch { /* server already aborted it */ }
    throw new Error(`${path.basename(file)} failed: ${err.message}`, { cause: err });
  }
}

async function up(sql, pool, target, markOnly) {
  const applied = await appliedVersions(pool);
  const pending = listMigrations().filter(m => !applied.has(m.version) && (!target || m.version <= target));
  if (markOnly) {
    const m = pending.find(x => x.version === markOnly);
    if (!m) throw new Error(`No pending migration ${markOnly}`);
    await pool.request().input('v', sql.NVarChar(10), m.version).input('n', sql.NVarChar(200), m.name)
      .query('INSERT INTO dbo.schema_migrations (version, name) VALUES (@v, @n)');
    console.log(`marked ${m.version}_${m.name} as applied (not run)`);
    return;
  }
  if (!pending.length) return console.log('Nothing to apply.');
  for (const m of pending) {
    await runFile(sql, pool, m.up, req => req.input('v', sql.NVarChar(10), m.version)
      .input('n', sql.NVarChar(200), m.name)
      .query('INSERT INTO dbo.schema_migrations (version, name) VALUES (@v, @n)'));
    console.log(`up   ${m.version}_${m.name}`);
  }
}

async function down(sql, pool, target) {
  const applied = await appliedVersions(pool);
  const done = listMigrations().filter(m => applied.has(m.version)).reverse();
  if (!done.length) return console.log('Nothing to roll back.');
  const toUndo = target ? done.filter(m => m.version >= target) : done.slice(0, 1);
  for (const m of toUndo) {
    await runFile(sql, pool, m.down, req => req.input('v', sql.NVarChar(10), m.version)
      .query('DELETE FROM dbo.schema_migrations WHERE version = @v'));
    console.log(`down ${m.version}_${m.name}`);
  }
}

async function status(pool) {
  const applied = await appliedVersions(pool);
  for (const m of listMigrations()) console.log(`${applied.has(m.version) ? '[x]' : '[ ]'} ${m.version}_${m.name}`);
}

function create(name) {
  if (!/^[a-z0-9_]+$/.test(name || '')) throw new Error('Usage: create <short_name> (lowercase, digits, _)');
  const last = listMigrations().at(-1);
  const version = String(last ? Number(last.version) + 1 : 0).padStart(3, '0');
  const base = path.join(DIR, `${version}_${name}`);
  fs.writeFileSync(`${base}.sql`, `-- ${version}_${name}: <what it adds>
-- Why: <the need>. Used by: <src/services/... module>.
-- Notes: <anything non-obvious: defaults, why SET NULL, pre-flight checks>.
-- Guard every statement (IF COL_LENGTH / IF NOT EXISTS) so a re-run is safe.
`);
  fs.writeFileSync(`${base}_rollback.sql`, `-- Rollback ${version}_${name}: undo exactly what the forward file did
-- (drop named defaults/constraints before their columns).
`);
  console.log(`created ${base}.sql and _rollback.sql`);
}

async function main(argv) {
  const [cmd, ...args] = argv;
  if (cmd === 'create') return create(args[0]);
  if (!['up', 'down', 'status'].includes(cmd)) {
    throw new Error('Usage: migrate up [version] [--mark-applied NNN] | down [version] | status | create <name>');
  }
  const { sql, getPool, close } = require('../src/db');
  const pool = await getPool();
  try {
    await ensureTable(pool);
    const markIdx = args.indexOf('--mark-applied');
    const mark = markIdx >= 0 ? args[markIdx + 1] : null;
    const target = args.find((a, i) => /^\d{3}$/.test(a) && (markIdx < 0 || i !== markIdx + 1));
    if (cmd === 'status') await status(pool);
    if (cmd === 'up') await up(sql, pool, target, mark);
    if (cmd === 'down') await down(sql, pool, target);
  } finally {
    await close();
  }
}

if (require.main === module) {
  main(process.argv.slice(2)).catch(err => {
    console.error(err.message);
    process.exit(1);
  });
}

module.exports = { splitBatches, listMigrations };
