-- Rollback 021_receipts. Refuses while receipts exist: they are money records.
IF OBJECT_ID('order_book.shop_receipts') IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.shop_receipts)
    THROW 50021, 'Cannot roll back 021_receipts: receipts exist. Export them before removing anything.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type LIKE 'receipt.%')
    THROW 50021, 'Cannot restore CK_audit_logs_event_type: audit_logs has receipt.* rows.', 1;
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
    'invoice.create', 'invoice.cancel', 'invoice.series_release'));
GO
DROP TABLE IF EXISTS order_book.shop_receipt_tenders;
GO
DROP TABLE IF EXISTS order_book.shop_receipts;
GO
