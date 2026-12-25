#!/usr/bin/env node
// One-off deploy step: move pre-/api uploads into the new layout and rewrite
// their URLs, so existing shop photos and ID proofs keep working behind the
// authenticated GET /api/files route.
//
//   node scripts/move-legacy-uploads.js           dry run: report only
//   node scripts/move-legacy-uploads.js --apply   copy files + update rows
//
// Old locations (served publicly before):
//   uploads/shop_images/<shop_id>/<file>, routes/uploads/shop_images/..., routes/shop_images/...
//   routes/EmployeeIdProof/<emp_id>/<file>
// New: uploads/<shop_images|id_proofs>/<company_id>/<uuid>.<ext>
// Files are copied, not moved; delete the old folders after checking the app.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { sql, getPool, close } = require('../src/db');
const uploads = require('../src/lib/uploads');

const BASE = path.join(__dirname, '..');
const MAGIC = { jpg: [0xff, 0xd8, 0xff], png: [0x89, 0x50, 0x4e, 0x47], pdf: [0x25, 0x50, 0x44, 0x46] };

function sniff(file) {
  const head = Buffer.alloc(4);
  const fd = fs.openSync(file, 'r');
  try { fs.readSync(fd, head, 0, 4, 0); } finally { fs.closeSync(fd); }
  return Object.keys(MAGIC).find(ext => MAGIC[ext].every((b, i) => head[i] === b)) || null;
}

const SOURCES = {
  shop: {
    table: 'dbo.shop_details', idCol: 'shop_id', urlCol: 'shop_image', folder: 'shop_images',
    pattern: /\/uploads\/shop_images\/(\d+)\/([^/?#]+)$/,
    dirs: ['uploads/shop_images', 'routes/uploads/shop_images', 'routes/shop_images'],
  },
  idProof: {
    table: 'dbo.employee_login', idCol: 'emp_id', urlCol: 'id_proof', folder: 'id_proofs',
    pattern: /\/upload\/EmployeeIdProof\/(\d+)\/([^/?#]+)$/,
    dirs: ['routes/EmployeeIdProof'],
  },
};

async function run(apply) {
  const pool = await getPool();
  const report = { moved: 0, missing: [], skipped: [] };
  for (const [name, s] of Object.entries(SOURCES)) {
    const rows = (await pool.request().query(
      `SELECT ${s.idCol} AS id, company_id, ${s.urlCol} AS url FROM ${s.table} WHERE ${s.urlCol} LIKE '%/upload%'`)).recordset;
    for (const row of rows) {
      const m = s.pattern.exec(row.url || '');
      if (!m || !row.company_id) { report.skipped.push(`${name} ${row.id}: ${row.url}`); continue; }
      const fileName = decodeURIComponent(m[2]);
      if (fileName.includes('/') || fileName.includes('\\') || fileName.includes('..')) { report.skipped.push(`${name} ${row.id}: unsafe name`); continue; }
      const src = s.dirs.map(d => path.join(BASE, d, m[1], fileName)).find(p => fs.existsSync(p));
      if (!src) { report.missing.push(`${name} ${row.id}: ${row.url}`); continue; }
      const ext = sniff(src);
      if (!ext || !uploads.FOLDERS[s.folder].includes(ext)) { report.skipped.push(`${name} ${row.id}: unsupported content`); continue; }
      const newName = `${crypto.randomUUID()}.${ext}`;
      const url = uploads.urlFor(s.folder, row.company_id, newName);
      if (apply) {
        const dir = path.join(uploads.ROOT, s.folder, row.company_id);
        fs.mkdirSync(dir, { recursive: true });
        fs.copyFileSync(src, path.join(dir, newName));
        await pool.request().input('id', sql.Int, row.id).input('url', sql.NVarChar(500), url)
          .query(`UPDATE ${s.table} SET ${s.urlCol} = @url WHERE ${s.idCol} = @id`);
      }
      report.moved++;
    }
  }
  console.log(`${apply ? 'Moved' : 'Would move'} ${report.moved} file(s).`);
  if (report.missing.length) console.log(`Missing on disk (${report.missing.length}):\n  ${report.missing.join('\n  ')}`);
  if (report.skipped.length) console.log(`Skipped (${report.skipped.length}):\n  ${report.skipped.join('\n  ')}`);
  if (!apply) console.log('Dry run. Re-run with --apply to copy files and update rows.');
}

run(process.argv.includes('--apply'))
  .catch(err => { console.error(err.message); process.exitCode = 1; })
  .finally(close);
