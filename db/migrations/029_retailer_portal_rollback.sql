-- Rollback 029_retailer_portal.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type LIKE 'portal.%' OR event_type LIKE 'quotation.%')
    THROW 50029, 'Cannot restore CK_audit_logs_event_type: audit_logs has Phase 8 rows.', 1;
GO
ALTER TABLE dbo.audit_logs DROP CONSTRAINT IF EXISTS CK_audit_logs_actor_kind;
GO
ALTER TABLE dbo.audit_logs WITH CHECK ADD CONSTRAINT CK_audit_logs_actor_kind
    CHECK (actor_kind IN ('admin', 'employee', 'superadmin', 'system'));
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
    'company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept'));
GO
DROP TABLE IF EXISTS order_book.quotations;
GO
DROP TABLE IF EXISTS order_book.portal_orders;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_source')
    ALTER TABLE order_book.orders DROP CONSTRAINT CK_orders_source;
GO
IF COL_LENGTH('order_book.orders', 'source') IS NOT NULL
BEGIN
    ALTER TABLE order_book.orders DROP CONSTRAINT DF_orders_source;
    ALTER TABLE order_book.orders DROP COLUMN source;
END
GO
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_details_portal_token')
    DROP INDEX UQ_shop_details_portal_token ON dbo.shop_details;
GO
IF COL_LENGTH('dbo.shop_details', 'portal_token') IS NOT NULL
    ALTER TABLE dbo.shop_details DROP COLUMN portal_token;
GO
IF COL_LENGTH('order_book.company', 'portal_enabled') IS NOT NULL
BEGIN
    ALTER TABLE order_book.company DROP CONSTRAINT DF_company_portal_enabled;
    ALTER TABLE order_book.company DROP COLUMN portal_enabled;
END
GO
