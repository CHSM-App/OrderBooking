// Business timestamps (checkIn/checkOut, punchIn/punchOut, order_date,
// delivered_on, ...) are stored as India wall-clock time, as they always have
// been: the app sent local times and the procedures used GETDATE(). Converting
// the existing mixed data to UTC is a risky backfill for no current gain.
// LIMIT: every tenant is in India (IST, no DST). If a tenant in another time
// zone appears, move these columns to UTC and convert per tenant for display.
// New internal tables (refresh_tokens, audit_logs, auth_lockouts) use UTC.
//
// Representation: the mssql driver sends a JS Date by its UTC components, so
// an "IST wall" Date is one whose UTC fields read as the Indian clock time.

const IST_OFFSET_MS = 330 * 60 * 1000;
const MAX_FUTURE_SKEW_MS = 10 * 60 * 1000;      // phone clock a little ahead
const MAX_OFFLINE_AGE_MS = 30 * 24 * 3600 * 1000; // queued offline for a month

const toIstWall = instant => new Date(instant.getTime() + IST_OFFSET_MS);
const nowIst = () => toIstWall(new Date());

// Parses a client timestamp (offline orders/visits). With a Z/offset it is an
// absolute instant; without one it is Indian wall time (what the app sends
// from DateTime.toIso8601String() on local times). Values outside the skew /
// age window fall back to server time rather than rejecting a record the
// salesperson has already acted on.
function clientTimeIst(value, now = new Date()) {
  if (value === undefined || value === null || value === '') return toIstWall(now);
  const s = String(value).trim();
  if (!/^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?)?(Z|[+-]\d{2}:?\d{2})?$/.test(s)) return toIstWall(now);
  const hasZone = /(Z|[+-]\d{2}:?\d{2})$/.test(s);
  const parsed = new Date(hasZone ? s : `${s.replace(' ', 'T')}Z`);
  if (Number.isNaN(parsed.getTime())) return toIstWall(now);
  const instantMs = hasZone ? parsed.getTime() : parsed.getTime() - IST_OFFSET_MS;
  if (instantMs > now.getTime() + MAX_FUTURE_SKEW_MS || instantMs < now.getTime() - MAX_OFFLINE_AGE_MS) {
    return toIstWall(now);
  }
  return new Date(instantMs + IST_OFFSET_MS);
}

module.exports = { IST_OFFSET_MS, toIstWall, nowIst, clientTimeIst };
