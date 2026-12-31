const express = require('express');
const shops = require('../services/shops');
const uploads = require('../lib/uploads');
const limits = require('../middleware/limits');
const { requireRole } = require('../middleware/auth');
const { badRequest } = require('../lib/errors');
const v = require('../lib/validate');
const { outletTypeFor, assertOutletType } = require('../services/scope');
const { gstinValid, stateOfGstin } = require('../lib/gst');

const router = express.Router();
const SHOP_TYPES = [1, 2]; // 1 = shop, 2 = distributor/godown

// Billing fields (migration 016). GSTIN and pincode come from anyone who adds
// a shop; credit limit and opening balance are the admin's, so an employee's
// values are ignored. state_code always comes from the GSTIN. WhatsApp, FSSAI
// and licence numbers (migration 038) are optional, like the GSTIN.
function billingFields(b, { admin }) {
  const gstin = v.isBlank(b.gstin) ? null : String(b.gstin).trim().toUpperCase();
  v.assert(
    v.str(b.gstin, 'gstin', { max: 15 }),
    gstin && !gstinValid(gstin) && 'Invalid GSTIN. Check the 15 characters.',
    v.str(b.pincode, 'pincode', { pattern: /^\d{6}$/, patternMsg: 'pincode must be 6 digits' }),
    v.mobile(b.whatsapp_no, 'whatsapp_no'),
    v.str(b.fssai_no, 'fssai_no', { pattern: /^\d{14}$/, patternMsg: 'fssai_no must be 14 digits' }),
    v.str(b.licence_no, 'licence_no', { max: 50 }),
    ...(admin ? [
      v.money(b.credit_limit, 'credit_limit'),
      v.num(b.opening_balance, 'opening_balance', { min: -99999999.99, max: 99999999.99, decimals: 2 }),
      v.str(b.opening_balance_date, 'opening_balance_date', { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'opening_balance_date must be YYYY-MM-DD' }),
    ] : []),
  );
  const out = { gstin, state_code: gstin ? stateOfGstin(gstin) : null, pincode: v.blankToNull(b.pincode),
    whatsapp_no: v.blankToNull(b.whatsapp_no), fssai_no: v.blankToNull(b.fssai_no), licence_no: v.blankToNull(b.licence_no) };
  if (admin) {
    out.credit_limit = v.isBlank(b.credit_limit) ? null : Number(b.credit_limit);
    out.opening_balance = v.isBlank(b.opening_balance) ? 0 : Number(b.opening_balance);
    out.opening_balance_date = v.blankToNull(b.opening_balance_date);
  }
  return out;
}

router.get('/', requireRole('admin'), async (req, res) => {
  res.json(await shops.list(req.user.company_id));
});

// Shops of one region and type (employee shop list). Field staff get their
// role's outlet type (SO: shops, ASM: distributors); type may be omitted.
router.get('/by-region', async (req, res) => {
  const ownType = outletTypeFor(req.user);
  v.assert(
    v.id(req.query.region_id, 'region_id', { required: true }),
    v.oneOf(req.query.type, 'type', SHOP_TYPES, { required: ownType == null }),
  );
  if (!v.isBlank(req.query.type)) assertOutletType(req.user, req.query.type);
  const type = ownType ?? Number(req.query.type);
  res.json(await shops.inRegion(req.user.company_id, Number(req.query.region_id), type));
});

// Multipart form (fields + optional "image"), as the app sends it. localId is
// the offline queue's id and makes retries idempotent.
router.post('/', limits.upload, uploads.single('shop_images'), async (req, res) => {
  const b = req.body;
  try {
    v.assert(
      v.str(b.shop_name, 'shop_name', { required: true, max: 50 }),
      v.str(b.owner_name, 'owner_name', { max: 50 }),
      v.str(b.address, 'address', { max: 250 }),
      v.mobile(b.mobile_no, 'mobile_no'),
      v.email(b.email, 'email'),
      v.id(b.region_id, 'region_id'),
      v.lat(b.latitude), v.lng(b.longitude),
      v.oneOf(b.type, 'type', SHOP_TYPES, { required: true }),
      v.clientId(b.localId, 'localId'),
    );
    const billing = billingFields(b, { admin: req.user.kind === 'admin' });
    assertOutletType(req.user, b.type);
    await uploads.verifyStored(req.file);
    const { shopId, created, shopImage } = await shops.create(req.user, {
      shop_name: v.titleCase(b.shop_name),
      owner_name: v.titleCase(b.owner_name),
      address: v.blankToNull(b.address),
      mobile_no: v.blankToNull(b.mobile_no),
      email: v.blankToNull(b.email),
      region_id: v.isBlank(b.region_id) ? null : Number(b.region_id),
      latitude: v.isBlank(b.latitude) ? null : Number(b.latitude),
      longitude: v.isBlank(b.longitude) ? null : Number(b.longitude),
      type: Number(b.type),
      shop_image: req.file ? uploads.urlFor('shop_images', req.user.company_id, req.file.filename) : null,
      client_shop_id: v.blankToNull(b.localId),
      ...billing,
    });
    // A replayed offline create keeps the first upload; drop the duplicate file.
    if (!created) await uploads.discard(req.file);
    res.status(created ? 201 : 200).json({
      success: true, shop_id: shopId, image_url: shopImage, message: 'Shop created successfully',
    });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

// Edits a shop's details (JSON). The fields not listed here (type,
// location, photo) have their own flows. The whole set is replaced: the
// app's form sends every field, so a blank one clears it. Field staff edit
// the details only: region, price list, distributor and credit stay the admin's.
router.put('/:id', async (req, res) => {
  const shopId = v.idParam(req.params.id, 'shop_id');
  const b = req.body;
  const admin = req.user.kind === 'admin';
  v.assert(
    v.str(b.shop_name, 'shop_name', { required: true, max: 50 }),
    v.str(b.owner_name, 'owner_name', { max: 50 }),
    v.str(b.address, 'address', { max: 250 }),
    v.mobile(b.mobile_no, 'mobile_no'),
    v.email(b.email, 'email'),
    v.id(b.region_id, 'region_id'),
    v.id(b.price_list_id, 'price_list_id'),
    v.id(b.distributor_id, 'distributor_id'),
  );
  await shops.update(req.user, shopId, {
    shop_name: v.titleCase(b.shop_name),
    owner_name: v.titleCase(b.owner_name),
    address: v.blankToNull(b.address),
    mobile_no: v.blankToNull(b.mobile_no),
    email: v.blankToNull(b.email),
    region_id: v.isBlank(b.region_id) ? null : Number(b.region_id),
    price_list_id: v.isBlank(b.price_list_id) ? null : Number(b.price_list_id),
    distributor_id: b.distributor_id === undefined ? undefined : (v.isBlank(b.distributor_id) ? null : Number(b.distributor_id)),
    ...billingFields(b, { admin }),
  }, { admin });
  res.json({ success: true, shop_id: shopId, message: 'Shop updated successfully' });
});

router.post('/:id/image', limits.upload, uploads.single('shop_images'), async (req, res) => {
  try {
    const shopId = v.idParam(req.params.id, 'shop_id');
    if (!req.file) throw badRequest('No file uploaded');
    await uploads.verifyStored(req.file);
    const url = uploads.urlFor('shop_images', req.user.company_id, req.file.filename);
    await shops.setImage(req.user, shopId, url);
    res.status(201).json({ success: true, shop_id: shopId, image_url: url });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

// Admins, and field staff for outlets of their own type (the app's shop list
// lets them remove shops).
router.delete('/:id', async (req, res) => {
  await shops.remove(req.user, v.idParam(req.params.id, 'shop_id'));
  res.json({ success: true, message: 'Shop deleted successfully' });
});

module.exports = router;
