// Company admins (owner + managers). Replaces sp_admin_login.
// The owner (is_superadmin = 1, created at sign-up) cannot be edited or
// removed through the manager endpoints.
const { sql, getPool, withTransaction } = require('../db');
const { notFound, conflict, forbidden } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { endSessions } = require('./auth');

const COLUMNS = 'a.admin_id, a.admin_name, a.mobile_no, a.email, a.role_id, a.company_id, a.active_status, a.is_superadmin';

async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT ${COLUMNS} FROM dbo.admin_login a
    WHERE a.company_id = @cid AND a.is_superadmin = 0 AND a.active_status = 0 ORDER BY a.admin_name`);
  return r.recordset;
}

async function me(adminId) {
  const pool = await getPool();
  const r = await pool.request().input('id', sql.Int, adminId).query(`
    SELECT ${COLUMNS}, c.company_name, c.address, c.gstin_no
    FROM dbo.admin_login a LEFT JOIN order_book.company c ON c.company_id = a.company_id
    WHERE a.admin_id = @id`);
  return r.recordset;
}

const isDuplicate = err => err.number === 2627 || err.number === 2601;
const duplicate = () => conflict('This mobile number or email is already in use.', 'DUPLICATE');

// Own profile; company details only for the owner.
async function updateMe(user, b) {
  try {
    await withTransaction(async tx => {
      await tx.request().input('id', sql.Int, user.id)
        .input('name', sql.NVarChar(50), b.admin_name).input('email', sql.NVarChar(50), b.email)
        .query('UPDATE dbo.admin_login SET admin_name = @name, email = @email WHERE admin_id = @id');
      if (user.is_owner) {
        await tx.request().input('cid', sql.NVarChar(30), user.company_id)
          .input('cname', sql.NVarChar(100), b.company_name).input('gst', sql.NVarChar(20), b.gstin_no)
          .input('addr', sql.NVarChar(250), b.address)
          // With GST on, the GSTIN is owned by PUT /api/settings (it checks the
          // checksum and sets state_code; CK_company_gst_needs_gstin forbids clearing it).
          .query(`UPDATE order_book.company
                  SET company_name = COALESCE(@cname, company_name), address = @addr,
                      gstin_no = CASE WHEN gst_enabled = 1 THEN gstin_no ELSE @gst END
                  WHERE company_id = @cid`);
      }
    });
  } catch (err) {
    if (isDuplicate(err)) throw duplicate();
    throw err;
  }
  await audit(user, 'admin.update', { entityId: user.id, label: b.admin_name });
}

async function create(user, b) {
  try {
    const pool = await getPool();
    const r = await pool.request()
      .input('name', sql.NVarChar(50), b.admin_name).input('m', sql.NVarChar(50), b.mobile_no)
      .input('email', sql.NVarChar(50), b.email).input('cid', sql.NVarChar(30), user.company_id)
      // Managers are always role 1 and never owners.
      .query(`INSERT INTO dbo.admin_login (admin_name, mobile_no, email, company_id, role_id, active_status, is_superadmin)
              OUTPUT inserted.admin_id VALUES (@name, @m, @email, @cid, 1, 0, 0)`);
    const adminId = r.recordset[0].admin_id;
    await audit(user, 'admin.create', { entityId: adminId, label: b.admin_name });
    return adminId;
  } catch (err) {
    if (isDuplicate(err)) throw duplicate();
    throw err;
  }
}

async function managerRow(requester, companyId, adminId) {
  const r = await requester.request().input('id', sql.Int, adminId).input('cid', sql.NVarChar(30), companyId)
    .query('SELECT admin_name, mobile_no, is_superadmin FROM dbo.admin_login WHERE admin_id = @id AND company_id = @cid AND active_status = 0');
  const row = r.recordset[0];
  if (!row) throw notFound('Admin not found');
  if (row.is_superadmin) throw forbidden('The company owner cannot be changed here.');
  return row;
}

async function update(user, adminId, b) {
  try {
    await withTransaction(async tx => {
      const before = await managerRow(tx, user.company_id, adminId);
      await tx.request().input('id', sql.Int, adminId)
        .input('name', sql.NVarChar(50), b.admin_name).input('m', sql.NVarChar(50), b.mobile_no)
        .input('email', sql.NVarChar(50), b.email)
        .query('UPDATE dbo.admin_login SET admin_name = @name, mobile_no = @m, email = @email WHERE admin_id = @id');
      // The mobile is the login identity: a change signs the old one out.
      if (before.mobile_no !== b.mobile_no) await endSessions(tx, 'admin', adminId);
    });
  } catch (err) {
    if (isDuplicate(err)) throw duplicate();
    throw err;
  }
  await audit(user, 'admin.update', { entityId: adminId, label: b.admin_name });
}

async function remove(user, adminId) {
  if (adminId === user.id) throw forbidden('You cannot remove yourself.');
  const row = await withTransaction(async tx => {
    const r = await managerRow(tx, user.company_id, adminId);
    await tx.request().input('id', sql.Int, adminId).query('UPDATE dbo.admin_login SET active_status = 1 WHERE admin_id = @id');
    await endSessions(tx, 'admin', adminId);
    return r;
  });
  await audit(user, 'admin.delete', { entityId: adminId, label: row.admin_name });
}

module.exports = { list, me, updateMe, create, update, remove };
