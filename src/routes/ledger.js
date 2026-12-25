// Shop accounts (FEATURE_PLAN.md Phase 4): a statement per shop, and the
// admin's outstanding list with ageing. Mounted on /api.
const express = require('express');
const ledger = require('../services/ledger');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

// Query: from, to (YYYY-MM-DD). Admins any shop; field staff the shops their role works with.
router.get('/shops/:id/ledger', async (req, res) => {
  const shopId = v.idParam(req.params.id, 'shop_id');
  v.assert(v.str(req.query.from, 'from', DATE), v.str(req.query.to, 'to', DATE));
  res.json(await ledger.statement(req.user, shopId, { from: v.blankToNull(req.query.from), to: v.blankToNull(req.query.to) }));
});

// Query: region_id, employee_id (that SO's region). Admin.
router.get('/outstanding', requireRole('admin'), async (req, res) => {
  v.assert(v.id(req.query.region_id, 'region_id'), v.id(req.query.employee_id, 'employee_id'));
  const n = val => (v.isBlank(val) ? null : Number(val));
  res.json(await ledger.outstanding(req.user, { region_id: n(req.query.region_id), employee_id: n(req.query.employee_id) }));
});

module.exports = router;
