// Daily expenses (migration 043). /mine: a field user's own (the owner in
// field mode too). /office: the owner's; lists the company's.
const express = require('express');
const dailyExpenses = require('../services/dailyExpenses');
const { requireRole, requireField } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

for (const [path, who] of [['/mine', requireField], ['/office', requireRole('admin')]]) {
  // Query: from, to. { expenses, titles }.
  router.get(path, who, async (req, res) => {
    v.assert(v.str(req.query.from, 'from', DATE), v.str(req.query.to, 'to', DATE));
    res.json(await dailyExpenses.list(req.user, { from: v.blankToNull(req.query.from), to: v.blankToNull(req.query.to) }));
  });

  // Body: { title, amount, client_id? }. For today.
  router.post(path, who, async (req, res) => {
    const b = req.body;
    v.assert(
      v.str(b.title, 'title', { required: true, max: 100 }),
      v.money(b.amount, 'amount', { required: true, min: 0.01 }),
      v.clientId(b.client_id, 'client_id'),
    );
    const r = await dailyExpenses.create(req.user, {
      title: b.title.trim(), amount: Number(b.amount), client_id: v.blankToNull(b.client_id),
    });
    res.status(r.created ? 201 : 200).json({ success: true, expense_id: r.expenseId, message: 'Expense added' });
  });
}

module.exports = router;
