-- Rollback 028_subscriptions.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type IN ('company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept'))
    THROW 50028, 'Cannot restore CK_audit_logs_event_type: audit_logs has Phase 7 rows.', 1;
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
    'expense.create', 'expense.approve', 'expense.reject'));
GO
DROP TABLE IF EXISTS order_book.terms_acceptances;
GO
DROP TABLE IF EXISTS order_book.account_deletion_requests;
GO
IF COL_LENGTH('order_book.company', 'plan') IS NOT NULL
BEGIN
    ALTER TABLE order_book.company DROP CONSTRAINT DF_company_plan, DF_company_allow_van, DF_company_allow_ai;
    ALTER TABLE order_book.company DROP COLUMN [plan], max_field_staff, trial_ends_at, allow_van_sales, allow_ai_scan;
END
GO
