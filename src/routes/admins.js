const express = require('express');
const admins = require('../services/admins');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
router.use(requireRole('admin'));

function managerBody(b) {
  v.assert(
    v.str(b.admin_name, 'admin_name', { required: true, max: 50 }),
    v.mobile(b.mobile_no, 'mobile_no', { required: true }),
    v.email(b.email, 'email'),
  );
  return { admin_name: v.titleCase(b.admin_name), mobile_no: b.mobile_no, email: v.blankToNull(b.email) };
}

router.get('/', async (req, res) => {
  res.json(await admins.list(req.user.company_id));
});

router.get('/me', async (req, res) => {
  res.json(await admins.me(req.user.id));
});

router.put('/me', async (req, res) => {
  const b = req.body;
  v.assert(
    v.str(b.admin_name, 'admin_name', { required: true, max: 50 }),
    v.email(b.email, 'email'),
    v.str(b.company_name, 'company_name', { max: 100 }),
    v.str(b.gstin_no, 'gstin_no', { max: 20, pattern: /^[0-9A-Z]{15}$/i, patternMsg: 'gstin_no must be a 15-character GSTIN' }),
    v.str(b.address, 'address', { max: 250 }),
  );
  await admins.updateMe(req.user, {
    admin_name: v.titleCase(b.admin_name),
    email: v.blankToNull(b.email),
    company_name: v.blankToNull(b.company_name),
    gstin_no: v.blankToNull(b.gstin_no)?.toUpperCase() ?? null,
    address: v.blankToNull(b.address),
  });
  res.json({ success: true, admin_id: req.user.id, message: 'Admin details updated successfully' });
});

router.post('/', async (req, res) => {
  const adminId = await admins.create(req.user, managerBody(req.body));
  res.status(201).json({ success: 1, admin_id: adminId, message: 'Admin added successfully' });
});

router.put('/:id', async (req, res) => {
  const adminId = v.idParam(req.params.id);
  await admins.update(req.user, adminId, managerBody(req.body));
  res.json({ success: 1, admin_id: adminId, message: 'Admin updated successfully' });
});

router.delete('/:id', async (req, res) => {
  await admins.remove(req.user, v.idParam(req.params.id));
  res.json({ success: 1, message: 'Admin deleted successfully' });
});

module.exports = router;
