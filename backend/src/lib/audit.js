// Append-only audit trail (dbo.audit_logs, migration 004). Call it AFTER the
// main transaction commits. It never throws and never blocks the caller: a
// failed audit write is logged, the user's action still succeeds.
const { sql, getPool } = require('../db');
const { logger } = require('../logger');

// Keep in sync with CK_audit_logs_event_type in the latest migration that
// recreates it (test/unit/settings.test.js checks this).
const EVENTS = new Set([
  'auth.login', 'auth.locked', 'auth.register', 'auth.token_reuse',
  'admin.create', 'admin.update', 'admin.delete',
  'employee.create', 'employee.update', 'employee.toggle_active', 'employee.id_proof',
  'region.create', 'region.update', 'region.delete',
  'shop.create', 'shop.update', 'shop.delete',
  'product.save', 'product.subtype_delete',
  'order.create', 'order.deliver', 'order.cancel',
  'company.verify', 'company.set_paid', 'payment.record',
  'settings.update', 'settings.logo',
  'price_list.save', 'price_list.delete',
  'invoice.create', 'invoice.cancel', 'invoice.series_release',
  'receipt.create', 'receipt.cancel',
  'credit_note.create', 'credit_note.cancel',
  'stock.adjust',
  'purchase.create', 'purchase.update', 'purchase.delete',
  'expense.create', 'expense.approve', 'expense.reject',
  'company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept',
  // Phase 8: the retailer link and quotations.
  'portal.link', 'portal.login', 'portal.order', 'portal.accept', 'portal.reject',
  'quotation.create', 'quotation.convert', 'quotation.cancel',
  // Phase 9: beats, targets, schemes, dispatch, order approval.
  'beat.save', 'beat.delete', 'target.save', 'target.delete', 'scheme.save', 'scheme.delete',
  'dispatch.create', 'dispatch.deliver', 'dispatch.close', 'order.approve', 'order.reject',
  // Migration 041: an order's delivery date changed.
  'order.reschedule',
]);

// actor: req.user ({ kind, id, company_id }) or { kind: 'superadmin' | 'system' }
async function audit(actor, event, { companyId, entityId, label, oldValues, newValues } = {}) {
  try {
    if (!EVENTS.has(event)) throw new Error(`unknown audit event ${event}`);
    const pool = await getPool();
    await pool.request()
      .input('company_id', sql.NVarChar(30), companyId ?? actor.company_id ?? null)
      .input('actor_kind', sql.NVarChar(12), actor.kind)
      .input('actor_id', sql.Int, actor.id ?? null)
      .input('event_type', sql.NVarChar(40), event)
      .input('entity_id', sql.NVarChar(50), entityId == null ? null : String(entityId))
      .input('label', sql.NVarChar(200), label ? String(label).slice(0, 200) : null)
      .input('old_values', sql.NVarChar(sql.MAX), oldValues ? JSON.stringify(oldValues) : null)
      .input('new_values', sql.NVarChar(sql.MAX), newValues ? JSON.stringify(newValues) : null)
      .query(`INSERT INTO dbo.audit_logs (company_id, actor_kind, actor_id, event_type, entity_id, label, old_values, new_values)
              VALUES (@company_id, @actor_kind, @actor_id, @event_type, @entity_id, @label, @old_values, @new_values)`);
  } catch (err) {
    logger.error({ err, event }, 'audit write failed');
  }
}

module.exports = { audit, EVENTS };
