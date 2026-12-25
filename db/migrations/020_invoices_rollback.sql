-- Rollback 020_invoices. Refuses while invoices exist: they are tax records.
IF OBJECT_ID('order_book.invoices') IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.invoices)
    THROW 50020, 'Cannot roll back 020_invoices: invoices exist. They are tax records; export them before removing anything.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type LIKE 'invoice.%')
    THROW 50020, 'Cannot restore CK_audit_logs_event_type: audit_logs has invoice.* rows.', 1;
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
    'price_list.save', 'price_list.delete'));
GO
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS FK_orders_invoice;
GO
DROP TABLE IF EXISTS order_book.invoice_series;
GO
DROP TABLE IF EXISTS order_book.invoice_items;
GO
DROP TABLE IF EXISTS order_book.invoices;
GO
