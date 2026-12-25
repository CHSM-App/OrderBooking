// Route distance + polyline via the Google Directions API (from routes/distCal.js).
// Directions accepts at most 8 waypoints + origin + destination, so long routes
// are split into overlapping batches of 10 points and the polylines merged.
const axios = require('axios');
const polyline = require('@mapbox/polyline');
const config = require('../config');

const MAX_POINTS = 10;
const MAX_RETRY = 2;

// [A..G] -> [A..J], [J..] — each batch starts where the previous one ended.
function createBatches(points) {
  const batches = [];
  for (let i = 0; i < points.length - 1; i += MAX_POINTS - 1) batches.push(points.slice(i, i + MAX_POINTS));
  return batches;
}

async function directions(points, attempt = 0) {
  const params = new URLSearchParams({
    origin: points[0],
    destination: points[points.length - 1],
    mode: 'driving',
    key: config.googleMapsKey || '',
  });
  if (points.length > 2) params.set('waypoints', points.slice(1, -1).join('|'));
  try {
    // Never log this URL: it carries the API key.
    const { data } = await axios.get(`https://maps.googleapis.com/maps/api/directions/json?${params}`, { timeout: 10000 });
    const route = data.routes && data.routes[0];
    if (!route) throw new Error(`Directions API returned ${data.status || 'no route'}`);
    let distance = 0;
    let duration = 0;
    for (const leg of route.legs) {
      distance += leg.distance.value; // metres
      duration += leg.duration.value; // seconds
    }
    return { distance, duration, polyline: route.overview_polyline.points };
  } catch (err) {
    if (attempt < MAX_RETRY) return directions(points, attempt + 1);
    throw err;
  }
}

function mergePolylines(encoded) {
  let coords = [];
  encoded.forEach((p, i) => {
    const decoded = polyline.decode(p);
    if (i > 0) decoded.shift(); // shared join point
    coords = coords.concat(decoded);
  });
  return polyline.encode(coords);
}

// points: [{ lat, lng }] in travel order -> { distanceKm, polyline|null }
async function routeSummary(points) {
  const coords = points.filter(p => p.lat != null && p.lng != null).map(p => `${p.lat},${p.lng}`);
  // No key (tests, local dev): no distance rather than a failing paid call.
  if (coords.length < 2 || !config.googleMapsKey) return { distanceKm: 0, polyline: null };
  let metres = 0;
  const lines = [];
  for (const batch of createBatches(coords)) {
    const r = await directions(batch);
    metres += r.distance;
    lines.push(r.polyline);
  }
  return { distanceKm: metres / 1000, polyline: mergePolylines(lines) };
}

module.exports = { createBatches, mergePolylines, routeSummary };
