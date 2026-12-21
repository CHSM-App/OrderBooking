const express = require('express');
const employees = require('../services/employees');
const visits = require('../services/visits');
const attendance = require('../services/attendance');
const uploads = require('../lib/uploads');
const limits = require('../middleware/limits');
const { requireRole, requireField, selfOrAdmin } = require('../middleware/auth');
const v = require('../lib/validate');
const { badRequest } = require('../lib/errors');

const router = express.Router();
const FIELD_ROLES = [2, 3]; // 2 = sales, 3 = distributor/godown staff

function employeeBody(b, { creating }) {
  v.assert(
    v.str(b.emp_name, 'emp_name', { required: creating, max: 50 }),
    v.mobile(b.emp_mobile, 'emp_mobile', { required: creating }),
    v.oneOf(b.role_id, 'role_id', FIELD_ROLES, { required: creating }),
    v.str(b.emp_address, 'emp_address', { max: 50 }),
    v.email(b.emp_email, 'emp_email'),
    v.id(b.region_id, 'region_id'),
  );
  return {
    emp_name: v.blankToNull(b.emp_name),
    emp_mobile: v.blankToNull(b.emp_mobile),
    role_id: v.isBlank(b.role_id) ? null : Number(b.role_id),
    emp_address: v.blankToNull(b.emp_address),
    emp_email: v.blankToNull(b.emp_email),
    region_id: v.isBlank(b.region_id) ? null : Number(b.region_id),
  };
}

// Params named :id are employee ids; employees may only use their own.
function empParam(req) {
  const empId = v.idParam(req.params.id, 'emp_id');
  selfOrAdmin(req, empId);
  return empId;
}

router.get('/', requireRole('admin'), async (req, res) => {
  res.json(await employees.list(req.user.company_id));
});

// Employee's own record (was /users/fetchEmployeeInfo/:mobile_no).
router.get('/me', requireField, async (req, res) => {
  res.json(await employees.get(req.user.company_id, req.user.id));
});

router.get('/mobile-check', requireRole('admin'), async (req, res) => {
  v.assert(v.mobile(req.query.mobile, 'mobile', { required: true }), v.int(req.query.exclude_emp_id, 'exclude_emp_id', { min: 0 }));
  res.json(await employees.mobileInUse(req.user.company_id, req.query.mobile, Number(req.query.exclude_emp_id || 0)));
});

router.get('/:id', async (req, res) => {
  res.json(await employees.get(req.user.company_id, empParam(req)));
});

router.post('/', requireRole('admin'), async (req, res) => {
  const empId = await employees.create(req.user, employeeBody(req.body, { creating: true }));
  res.status(201).json({ success: true, emp_id: empId, message: 'Employee added successfully' });
});

router.put('/:id', async (req, res) => {
  const empId = empParam(req);
  const body = employeeBody(req.body, { creating: false });
  if (req.user.kind === 'employee') {
    // Self-service profile edit: identity, role and region stay admin-only.
    body.emp_mobile = null;
    body.role_id = null;
    body.region_id = null;
  }
  await employees.update(req.user, empId, body);
  res.json({ success: true, emp_id: empId, message: 'Employee updated successfully' });
});

router.post('/:id/toggle-active', requireRole('admin'), async (req, res) => {
  const status = await employees.toggleActive(req.user, v.idParam(req.params.id, 'emp_id'));
  res.json({ success: true, active_status: status, message: status === 1 ? 'Employee deactivated' : 'Employee activated' });
});

router.post('/:id/id-proof', requireRole('admin'), limits.upload, uploads.single('id_proofs'), async (req, res) => {
  const empId = v.idParam(req.params.id, 'emp_id');
  try {
    if (!req.file) throw badRequest('No file uploaded');
    await uploads.verifyStored(req.file);
    const url = uploads.urlFor('id_proofs', req.user.company_id, req.file.filename);
    await employees.setIdProof(req.user, empId, url);
    res.status(201).json({ success: true, message: 'Employee ID proof uploaded successfully', urls: [url] });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

// History views for one employee (admin: any in company; employee: self).
router.get('/:id/attendance', async (req, res) => {
  res.json(await attendance.history(req.user.company_id, empParam(req)));
});

router.get('/:id/visits', async (req, res) => {
  res.json(await visits.routesWithShops(req.user.company_id, empParam(req)));
});

router.get('/:id/visit-points', async (req, res) => {
  res.json(await visits.points(req.user.company_id, empParam(req)));
});

router.get('/:id/visit-orders', async (req, res) => {
  res.json(await visits.withOrders(req.user.company_id, empParam(req)));
});

module.exports = router;
