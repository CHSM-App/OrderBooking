const express = require('express');
const regions = require('../services/regions');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

function body(b) {
  v.assert(
    v.str(b.region_name, 'region_name', { required: true, max: 100 }),
    v.str(b.pincode, 'pincode', { max: 10, pattern: /^\d{6}$/, patternMsg: 'pincode must be 6 digits' }),
    v.str(b.district, 'district', { max: 50 }),
    v.str(b.state, 'state', { max: 50 }),
  );
  return {
    region_name: v.titleCase(b.region_name),
    pincode: v.blankToNull(b.pincode),
    district: v.titleCase(b.district),
    state: v.titleCase(b.state),
  };
}

// Employees read regions (shop forms); only admins change them.
router.get('/', async (req, res) => {
  res.json(await regions.list(req.user.company_id));
});

router.post('/', requireRole('admin'), async (req, res) => {
  const regionId = await regions.create(req.user, body(req.body));
  res.status(201).json({ success: true, region_id: regionId, message: 'Region added successfully' });
});

router.put('/:id', requireRole('admin'), async (req, res) => {
  const regionId = v.idParam(req.params.id);
  await regions.update(req.user, regionId, body(req.body));
  res.json({ success: true, region_id: regionId, message: 'Region updated successfully' });
});

router.delete('/:id', requireRole('admin'), async (req, res) => {
  await regions.remove(req.user, v.idParam(req.params.id));
  res.json({ success: true, message: 'Region deleted successfully' });
});

module.exports = router;
