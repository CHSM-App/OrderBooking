#!/usr/bin/env node
// One-off deploy step: store existing names Title Case, as the routes now do
// for every new or edited one (lib/validate.js titleCase).
//
//   node scripts/titlecase-names.js           dry run: report only
//   node scripts/titlecase-names.js --apply   update the rows that change
//
// Master data only: issued documents (order and invoice line snapshots) keep
// the names they were printed with.
const { sql, getPool, close } = require('../src/db');
const { titleCase } = require('../src/lib/validate');

const COLUMNS = [
  ['dbo.shop_details', 'shop_id', ['shop_name', 'owner_name']],
  ['dbo.employee_login', 'emp_id', ['emp_name']],
  ['dbo.admin_login', 'admin_id', ['admin_name']],
  ['dbo.products', 'product_id', ['product_name']],
  ['dbo.region', 'region_id', ['region_name', 'district', 'state']],
  ['order_book.staff', 'staff_id', ['staff_name']],
];

async function run(apply) {
  const pool = await getPool();
  let changed = 0;
  for (const [table, idCol, cols] of COLUMNS) {
    for (const col of cols) {
      const rows = (await pool.request().query(`SELECT ${idCol} AS id, ${col} AS v FROM ${table} WHERE ${col} IS NOT NULL`)).recordset;
      for (const r of rows) {
        const next = titleCase(r.v);
        if (next === r.v || next == null) continue;
        changed++;
        if (!apply) { console.log(`${table}.${col} ${r.id}: "${r.v}" -> "${next}"`); continue; }
        await pool.request().input('id', sql.Int, r.id).input('v', sql.NVarChar(100), next)
          .query(`UPDATE ${table} SET ${col} = @v WHERE ${idCol} = @id`);
      }
    }
  }
  console.log(`${apply ? 'Updated' : 'Would update'} ${changed} name(s).`);
  if (!apply) console.log('Dry run. Re-run with --apply to update the rows.');
}

run(process.argv.includes('--apply'))
  .catch(err => { console.error(err.message); process.exitCode = 1; })
  .finally(close);
