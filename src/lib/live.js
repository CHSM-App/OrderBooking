// The live admin feed (FEATURE_PLAN.md Phase 7; Billing Software's realtime.js
// idea, over Server-Sent Events instead of WebSockets so it needs no
// package). Open admin screens hold GET /api/events and refresh when a tiny
// { type } event arrives: order, invoice, receipt, notification.
// ponytail: clients live in this process's memory; one iisnode process
// (web.config). With more processes, publish through Redis pub/sub.

const clients = new Map(); // company_id -> Set<{ res, kind, id }>

function subscribe(user, res) {
  const set = clients.get(user.company_id) || new Set();
  const client = { res, kind: user.kind, id: user.id };
  set.add(client);
  clients.set(user.company_id, set);
  return () => {
    set.delete(client);
    if (!set.size) clients.delete(user.company_id);
  };
}

/**
 * Sends { type, ...data } to the company's connected clients. to: 'admin'
 * (every admin), or { kind, id } for one user.
 */
function publish(companyId, event, to = 'admin') {
  const set = clients.get(companyId);
  if (!set) return;
  const line = `data: ${JSON.stringify(event)}\n\n`;
  for (const c of set) {
    const match = to === 'admin' ? c.kind === 'admin' : c.kind === to.kind && c.id === to.id;
    if (match) c.res.write(line);
  }
}

const connected = () => [...clients.values()].reduce((s, set) => s + set.size, 0);

module.exports = { subscribe, publish, connected };
