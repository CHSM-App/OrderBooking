// Expense and travel-allowance claims (FEATURE_PLAN.md Phase 6).
const express = require('express');
const expenses = require('../services/expenses');
const uploads = require('../lib/uploads');
const limits = require('../middleware/limits');
const { requireRole, requireField } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

// Query: status, employee_id, from, to. Employees see their own.
router.get('/', async (req, res) => {
  const q = req.query;
  v.assert(
    v.oneOf(q.status, 'status', ['pending', 'approved', 'rejected']), v.id(q.employee_id, 'employee_id'),
    v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE),
  );
  res.json(await expenses.list(req.user, {
    status: v.blankToNull(q.status), employee_id: v.isBlank(q.employee_id) ? null : Number(q.employee_id),
    from: v.blankToNull(q.from), to: v.blankToNull(q.to),
  }));
});

// What a travel claim for that day would pay. Query: date.
router.get('/travel', requireField, async (req, res) => {
  v.assert(v.str(req.query.date, 'date', { required: true, ...DATE }));
  res.json(await expenses.travelFor(req.user, req.query.date));
});

// Multipart: claim_date, type, amount (not for travel), description, client_claim_id, image (bill photo).
router.post('/', requireField, limits.upload, uploads.single('expense_bills'), async (req, res) => {
  const b = req.body;
  try {
    v.assert(
      v.str(b.claim_date, 'claim_date', { required: true, ...DATE }),
      v.oneOf(b.type, 'type', ['travel', 'food', 'stay', 'other'], { required: true }),
      b.type !== 'travel' && v.money(b.amount, 'amount', { required: true }),
      v.str(b.description, 'description', { max: 200 }),
      v.clientId(b.client_claim_id, 'client_claim_id'),
    );
    // Up to 60 days back, not ahead.
    const ageDays = (Date.now() - Date.parse(`${b.claim_date}T00:00:00+05:30`)) / 864e5;
    v.assert((ageDays > 61 || ageDays < -1) && 'claim_date must be within the last 60 days');
    await uploads.verifyStored(req.file);
    const r = await expenses.create(req.user, {
      claim_date: b.claim_date, type: b.type, amount: v.isBlank(b.amount) ? null : Number(b.amount),
      description: v.blankToNull(b.description), client_claim_id: v.blankToNull(b.client_claim_id),
      bill_url: req.file ? uploads.urlFor('expense_bills', req.user.company_id, req.file.filename) : null,
    });
    if (!r.created) await uploads.discard(req.file);
    res.status(r.created ? 201 : 200).json({ success: true, claim_id: r.claimId, message: 'Claim submitted' });
  } catch (err) {
    await uploads.discard(req.file);
    throw err;
  }
});

// Admin. Body: { status: approved | rejected, note? }.
router.post('/:id/decide', requireRole('admin'), async (req, res) => {
  const id = v.idParam(req.params.id, 'claim_id');
  v.assert(
    v.oneOf(req.body.status, 'status', ['approved', 'rejected'], { required: true }),
    v.str(req.body.note, 'note', { max: 200 }),
  );
  await expenses.decide(req.user, id, req.body.status, v.blankToNull(req.body.note));
  res.json({ success: true, message: `Claim ${req.body.status}` });
});

module.exports = router;
