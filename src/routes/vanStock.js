// Van stock (migration 039): what is on each field employee's vehicle.
// Admins load, unload and count any van; a field user, their own.
const express = require('express');
const vanStock = require('../services/vanStock');
const { requireRole } = require('../middleware/auth');
const { nowIst } = require('../lib/dates');
const v = require('../lib/validate');

const router = express.Router();
const admin = requireRole('admin');
const DATE = { pattern: /^\d{4}-\d{2}-\d{2}$/, patternMsg: 'must be YYYY-MM-DD' };

router.get('/', admin, async (req, res) => {
  res.json(await vanStock.list(req.user));
});

// One van's day: per unit, opening (left from earlier days), in, out and closing. Query: date (default today).
router.get('/:empId', async (req, res) => {
  const empId = v.idParam(req.params.empId, 'empId');
  v.assert(v.str(req.query.date, 'date', DATE));
  res.json(await vanStock.book(req.user, empId, v.blankToNull(req.query.date) ?? nowIst().toISOString().slice(0, 10)));
});

// Body: { mode: load | unload | count, lines: [{ sub_item_id, qty (pieces) }], note? }.
// A field user's own van only (another's is 404).
router.post('/:empId', async (req, res) => {
  const empId = v.idParam(req.params.empId, 'empId');
  const b = req.body;
  const lines = Array.isArray(b.lines) ? b.lines : [];
  v.assert(
    v.oneOf(b.mode, 'mode', ['load', 'unload', 'count'], { required: true }),
    v.arr(b.lines, 'lines', { min: 1, max: 200 }),
    ...lines.flatMap((l, i) => [
      v.id(l?.sub_item_id, `lines[${i}].sub_item_id`, { required: true }),
      v.int(l?.qty, `lines[${i}].qty`, { required: true, min: b.mode === 'count' ? 0 : 1, max: 100000000 }),
    ]),
    v.str(b.note, 'note', { max: 200 }),
  );
  await vanStock.adjust(req.user, empId, {
    mode: b.mode, lines: lines.map(l => ({ sub_item_id: Number(l.sub_item_id), qty: Number(l.qty) })), note: v.blankToNull(b.note),
  });
  res.json({ success: true, message: 'Van stock updated' });
});

module.exports = router;
