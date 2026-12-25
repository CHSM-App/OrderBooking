// Sales regions. Replaces sp_region.
const { sql, getPool } = require('../db');
const { notFound, conflict } = require('../lib/errors');
const { audit } = require('../lib/audit');

async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT region_id, region_name, pincode, district, state, created_by, company_id
    FROM dbo.region WHERE company_id = @cid ORDER BY region_name`);
  return r.recordset;
}

const bind = (req, b) => req
  .input('name', sql.NVarChar(100), b.region_name)
  .input('pin', sql.NVarChar(10), b.pincode)
  .input('district', sql.NVarChar(50), b.district)
  .input('state', sql.NVarChar(50), b.state);

async function create(user, b) {
  const pool = await getPool();
  const r = await bind(pool.request(), b)
    .input('by', sql.Int, user.id)
    .input('cid', sql.NVarChar(30), user.company_id)
    .query(`INSERT INTO dbo.region (region_name, pincode, district, state, created_by, company_id)
            OUTPUT inserted.region_id VALUES (@name, @pin, @district, @state, @by, @cid)`);
  const regionId = r.recordset[0].region_id;
  await audit(user, 'region.create', { entityId: regionId, label: b.region_name });
  return regionId;
}

async function update(user, regionId, b) {
  const pool = await getPool();
  const r = await bind(pool.request(), b)
    .input('id', sql.Int, regionId)
    .input('cid', sql.NVarChar(30), user.company_id)
    .query(`UPDATE dbo.region SET region_name = @name, pincode = @pin, district = @district, state = @state
            WHERE region_id = @id AND company_id = @cid`);
  if (r.rowsAffected[0] !== 1) throw notFound('Region not found');
  await audit(user, 'region.update', { entityId: regionId, label: b.region_name });
}

// Hard delete only while nothing points at the region.
async function remove(user, regionId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, regionId).input('cid', sql.NVarChar(30), user.company_id).query(`
    SELECT region_name,
           (SELECT COUNT(*) FROM dbo.shop_details WHERE region_id = @id) AS shops,
           (SELECT COUNT(*) FROM dbo.employee_login WHERE region_id = @id) AS employees
    FROM dbo.region WHERE region_id = @id AND company_id = @cid`);
  const row = r.recordset[0];
  if (!row) throw notFound('Region not found');
  if (row.shops || row.employees) {
    throw conflict('This region still has shops or employees. Move them to another region first.', 'REGION_IN_USE');
  }
  await pool.request().input('id', sql.Int, regionId).input('cid', sql.NVarChar(30), user.company_id)
    .query('DELETE FROM dbo.region WHERE region_id = @id AND company_id = @cid');
  await audit(user, 'region.delete', { entityId: regionId, label: row.region_name });
}

module.exports = { list, create, update, remove };
