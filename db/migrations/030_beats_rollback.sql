-- Rollback 030_beats.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type IN ('beat.save', 'beat.delete', 'target.save', 'target.delete',
    'scheme.save', 'scheme.delete', 'dispatch.create', 'dispatch.deliver', 'dispatch.close', 'order.approve', 'order.reject'))
    THROW 50030, 'Cannot restore CK_audit_logs_event_type: audit_logs has Phase 9 rows.', 1;
GO
ALTER TABLE dbo.audit_logs DROP CONSTRAINT IF EXISTS CK_audit_logs_event_type;
GO
ALTER TABLE dbo.audit_logs WITH CHECK ADD CONSTRAINT CK_audit_logs_event_type CHECK (event_type IN (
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
    'portal.link', 'portal.login', 'portal.order', 'portal.accept', 'portal.reject',
    'quotation.create', 'quotation.convert', 'quotation.cancel'));
GO
DROP TABLE IF EXISTS order_book.beat_shops;
GO
DROP TABLE IF EXISTS order_book.beats;
GO
