const express = require('express');
const visits = require('../services/visits');
const { requireRole } = require('../middleware/auth');
const v = require('../lib/validate');

const router = express.Router();

// Body keys match the app's VisitPayload (lat, lng, punch_in, ...); localId is
// the offline queue's id and makes retries idempotent.
router.post('/', requireRole('employee'), async (req, res) => {
  const b = req.body;
  v.assert(
    v.lat(b.lat, 'lat', { required: true }),
    v.lng(b.lng, 'lng', { required: true }),
    v.str(b.punch_in, 'punch_in', { max: 40 }),
    v.str(b.punch_out, 'punch_out', { max: 40 }),
    v.num(b.accuracy, 'accuracy', { min: 0, max: 9999.99 }),
    v.id(b.shop_id, 'shop_id'),
    v.clientId(b.localId, 'localId'),
  );
  const { locationId, created } = await visits.add(req.user, {
    lat: Number(b.lat),
    lng: Number(b.lng),
    punch_in: v.blankToNull(b.punch_in),
    punch_out: v.blankToNull(b.punch_out),
    accuracy: v.isBlank(b.accuracy) ? null : Math.round(Number(b.accuracy) * 100) / 100,
    shop_id: v.isBlank(b.shop_id) ? null : Number(b.shop_id),
    client_visit_id: v.blankToNull(b.localId),
  });
  res.status(created ? 201 : 200).json({ success: true, location_id: locationId, message: 'Location added successfully' });
});

module.exports = router;
