// Shops and distributors (type 1 = shop, 2 = distributor). Replaces sp_shop_details.
const { sql, getPool } = require('../db');
const { badRequest, notFound } = require('../lib/errors');
const { audit } = require('../lib/audit');
const { assertOwned, assertShopFor } = require('./scope');
const priceLists = require('./priceLists');

const COLUMNS = `s.shop_id, s.shop_name, s.owner_name, s.address, s.mobile_no, s.email, s.region_id, s.created_by,
  s.latitude, s.longitude, s.type, s.company_id, s.active_status, s.shop_image,
  s.gstin, s.state_code, s.pincode, s.price_list_id, s.credit_limit, s.opening_balance, s.opening_balance_date, s.distributor_id,
  s.whatsapp_no, s.fssai_no, s.licence_no`;

async function list(companyId) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).query(`
    SELECT ${COLUMNS}, s.shop_image AS shop_selfie, r.region_name
    FROM dbo.shop_details s LEFT JOIN dbo.region r ON r.region_id = s.region_id
    WHERE s.company_id = @cid AND s.active_status = 0`);
  return r.recordset;
}

async function inRegion(companyId, regionId, type) {
  const pool = await getPool();
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId)
    .input('region', sql.Int, regionId).input('type', sql.Int, type).query(`
      SELECT ${COLUMNS} FROM dbo.shop_details s
      WHERE s.company_id = @cid AND s.region_id = @region AND s.type = @type AND s.active_status = 0
      ORDER BY s.shop_name`);
  return r.recordset;
}

async function findByClientId(pool, companyId, clientShopId) {
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('cs', sql.NVarChar(64), clientShopId)
    .query('SELECT shop_id, shop_image FROM dbo.shop_details WHERE company_id = @cid AND client_shop_id = @cs');
  return r.recordset[0] || null;
}

// Returns { shopId, created, shopImage }. Idempotent on client_shop_id (the
// app's offline localId): a retry returns the shop created the first time.
async function create(user, b) {
  const pool = await getPool();
  if (b.client_shop_id) {
    const existing = await findByClientId(pool, user.company_id, b.client_shop_id);
    if (existing) return { shopId: existing.shop_id, created: false, shopImage: existing.shop_image };
  }
  if (b.region_id) await assertOwned(pool, 'region', b.region_id, user.company_id, 'region');
  let r;
  try {
    r = await insert(pool, user, b);
  } catch (err) {
    if ((err.number === 2627 || err.number === 2601) && b.client_shop_id) {
      const existing = await findByClientId(pool, user.company_id, b.client_shop_id);
      if (existing) return { shopId: existing.shop_id, created: false, shopImage: existing.shop_image };
    }
    throw err;
  }
  const shopId = r.recordset[0].shop_id;
  await audit(user, 'shop.create', { entityId: shopId, label: b.shop_name });
  return { shopId, created: true, shopImage: b.shop_image };
}

// The billing columns (migration 016) and licence columns (038), as parameters on a request.
const billingInputs = (req, b) => req
  .input('gstin', sql.NVarChar(15), b.gstin ?? null).input('state', sql.Char(2), b.state_code ?? null)
  .input('pin', sql.NVarChar(6), b.pincode ?? null).input('limit', sql.Decimal(12, 2), b.credit_limit ?? null)
  .input('ob', sql.Decimal(12, 2), b.opening_balance ?? 0).input('obd', sql.Date, b.opening_balance_date ?? null)
  .input('wa', sql.NVarChar(50), b.whatsapp_no ?? null).input('fssai', sql.NVarChar(14), b.fssai_no ?? null)
  .input('lic', sql.NVarChar(50), b.licence_no ?? null);

function insert(pool, user, b) {
  return billingInputs(pool.request(), b)
    .input('name', sql.NVarChar(50), b.shop_name).input('owner', sql.NVarChar(50), b.owner_name)
    .input('addr', sql.NVarChar(250), b.address).input('m', sql.NVarChar(50), b.mobile_no)
    .input('email', sql.NVarChar(50), b.email).input('region', sql.Int, b.region_id)
    .input('by', sql.Int, user.id).input('cid', sql.NVarChar(30), user.company_id)
    .input('img', sql.NVarChar(500), b.shop_image).input('lat', sql.Decimal(10, 6), b.latitude)
    .input('lng', sql.Decimal(10, 6), b.longitude).input('type', sql.Int, b.type)
    .input('cs', sql.NVarChar(64), b.client_shop_id)
    .query(`INSERT INTO dbo.shop_details (shop_name, owner_name, address, mobile_no, email, region_id, created_by,
              company_id, shop_image, latitude, longitude, type, active_status, client_shop_id,
              gstin, state_code, pincode, credit_limit, opening_balance, opening_balance_date,
              whatsapp_no, fssai_no, licence_no)
            OUTPUT inserted.shop_id
            VALUES (@name, @owner, @addr, @m, @email, @region, @by, @cid, @img, @lat, @lng, @type, 0, @cs,
              @gstin, @state, @pin, @limit, @ob, @obd, @wa, @fssai, @lic)`);
}

// The distributor that supplies a shop (Phase 9): an active type-2 outlet of
// the company; a distributor has none itself.
async function assertDistributor(pool, companyId, shopId, distributorId) {
  if (distributorId === shopId) throw badRequest('A shop cannot be its own distributor.');
  const r = await pool.request().input('cid', sql.NVarChar(30), companyId).input('d', sql.Int, distributorId)
    .input('s', sql.Int, shopId).query(`
      SELECT (SELECT type FROM dbo.shop_details WHERE shop_id = @d AND company_id = @cid AND active_status = 0) AS dtype,
             (SELECT type FROM dbo.shop_details WHERE shop_id = @s AND company_id = @cid) AS stype`);
  const { dtype, stype } = r.recordset[0];
  if (dtype == null) throw notFound('Distributor not found');
  if (dtype !== 2) throw badRequest('Choose a distributor (an outlet of type distributor).');
  if (stype === 2) throw badRequest('A distributor is not supplied by another distributor here.');
}

// Edit (PUT /api/shops/:id): replaces the editable fields.
// distributor_id left out keeps its value (older apps do not send it).
// admin false (field staff): a shop of their outlet type, and region, price
// list, distributor and credit keep what the admin set.
async function update(user, shopId, b, { admin = true } = {}) {
  const pool = await getPool();
  if (admin) {
    if (b.distributor_id) await assertDistributor(pool, user.company_id, shopId, b.distributor_id);
    if (b.region_id) await assertOwned(pool, 'region', b.region_id, user.company_id, 'region');
    if (b.price_list_id) await priceLists.assertActive(pool, user.company_id, b.price_list_id);
  } else {
    await assertShopFor(pool, user, shopId);
  }
  const r = await billingInputs(pool.request(), b).input('admin', sql.Bit, admin ? 1 : 0)
    .input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
    .input('list', sql.Int, b.price_list_id ?? null)
    .input('name', sql.NVarChar(50), b.shop_name).input('owner', sql.NVarChar(50), b.owner_name)
    .input('addr', sql.NVarChar(250), b.address).input('m', sql.NVarChar(50), b.mobile_no)
    .input('email', sql.NVarChar(50), b.email).input('region', sql.Int, b.region_id)
    .input('distSet', sql.Bit, b.distributor_id !== undefined).input('dist', sql.Int, b.distributor_id ?? null)
    .query(`UPDATE dbo.shop_details SET shop_name = @name, owner_name = @owner, address = @addr, mobile_no = @m,
              email = @email, gstin = @gstin, state_code = @state, pincode = @pin,
              whatsapp_no = @wa, fssai_no = @fssai, licence_no = @lic,
              region_id = CASE WHEN @admin = 1 THEN @region ELSE region_id END,
              credit_limit = CASE WHEN @admin = 1 THEN @limit ELSE credit_limit END,
              opening_balance = CASE WHEN @admin = 1 THEN @ob ELSE opening_balance END,
              opening_balance_date = CASE WHEN @admin = 1 THEN @obd ELSE opening_balance_date END,
              price_list_id = CASE WHEN @admin = 1 THEN @list ELSE price_list_id END,
              distributor_id = CASE WHEN @admin = 1 AND @distSet = 1 THEN @dist ELSE distributor_id END
            WHERE shop_id = @id AND company_id = @cid AND active_status = 0`);
  if (r.rowsAffected[0] !== 1) throw notFound('Shop not found');
  await audit(user, 'shop.update', { entityId: shopId, label: b.shop_name, newValues: b });
}

async function setImage(user, shopId, url) {
  const pool = await getPool();
  await assertShopFor(pool, user, shopId);
  const r = await pool.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id)
    .input('img', sql.NVarChar(500), url)
    .query('UPDATE dbo.shop_details SET shop_image = @img WHERE shop_id = @id AND company_id = @cid AND active_status = 0');
  if (r.rowsAffected[0] !== 1) throw notFound('Shop not found');
  await audit(user, 'shop.update', { entityId: shopId, newValues: { shop_image: url } });
}

// Soft delete: past visits and orders keep pointing at the shop.
async function remove(user, shopId) {
  const pool = await getPool();
  await assertShopFor(pool, user, shopId);
  const r = await pool.request().input('id', sql.Int, shopId).input('cid', sql.NVarChar(30), user.company_id).query(`
    UPDATE dbo.shop_details SET active_status = 1 OUTPUT inserted.shop_name
    WHERE shop_id = @id AND company_id = @cid AND active_status = 0`);
  if (!r.recordset.length) throw notFound('Shop not found');
  await audit(user, 'shop.delete', { entityId: shopId, label: r.recordset[0].shop_name });
}

module.exports = { list, inRegion, create, update, setImage, remove };
