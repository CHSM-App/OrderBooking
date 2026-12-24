// Stock (FEATURE_PLAN.md Phase 5). Admin.
const express = require('express');
const stock = require('../services/stock');
const v = require('../lib/validate');
const { nowIst } = require('../lib/dates');

const router = express.Router();
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

// Every unit with its stock (pieces), purchase cost and value.
router.get('/', async (req, res) => {
  res.json(await stock.summary(req.user));
});

router.get('/low', async (req, res) => {
  res.json(await stock.low(req.user));
});

// Query: from, to (default this month), sub_item_id (adds that unit's rows).
router.get('/movements', async (req, res) => {
  const q = req.query;
  v.assert(v.str(q.from, 'from', DATE), v.str(q.to, 'to', DATE), v.id(q.sub_item_id, 'sub_item_id'));
  const today = nowIst().toISOString().slice(0, 10);
  res.json(await stock.movements(req.user, {
    from: v.blankToNull(q.from) ?? `${today.slice(0, 8)}01`, to: v.blankToNull(q.to) ?? today,
    sub_item_id: v.isBlank(q.sub_item_id) ? null : Number(q.sub_item_id),
  }));
});

// Open batches, first expiry first. Query: sub_item_id, days (expiring within; expired included).
router.get('/batches', async (req, res) => {
  const q = req.query;
  v.assert(v.id(q.sub_item_id, 'sub_item_id'), v.int(q.days, 'days', { min: 0, max: 3650 }));
  res.json(await stock.batches(req.user, {
    sub_item_id: v.isBlank(q.sub_item_id) ? null : Number(q.sub_item_id),
    days: v.isBlank(q.days) ? null : Number(q.days),
  }));
});

// Body: { sub_item_id, mode: opening | count | damage, qty (pieces), batch_id?, note? }.
router.post('/adjust', async (req, res) => {
  const b = req.body;
  v.assert(
    v.id(b.sub_item_id, 'sub_item_id', { required: true }),
    v.oneOf(b.mode, 'mode', ['opening', 'count', 'damage'], { required: true }),
    v.int(b.qty, 'qty', { required: true, min: 0, max: 100000000 }),
    b.mode === 'damage' && Number(b.qty) === 0 && 'qty must be more than 0',
    v.id(b.batch_id, 'batch_id'),
    v.str(b.note, 'note', { max: 200 }),
  );
  await stock.adjust(req.user, {
    sub_item_id: Number(b.sub_item_id), mode: b.mode, qty: Number(b.qty),
    batch_id: v.isBlank(b.batch_id) ? null : Number(b.batch_id), note: v.blankToNull(b.note),
  });
  res.json({ success: true, message: 'Stock updated' });
});

module.exports = router;
