-- Rollback 018_price_lists. Shops lose their list; the lists are dropped.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type IN ('price_list.save', 'price_list.delete'))
    THROW 50018, 'Cannot restore CK_audit_logs_event_type: audit_logs has price_list.* rows. Delete them first if you really mean to roll back.', 1;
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
    'order.create', 'order.deliver',
    'company.verify', 'company.set_paid', 'payment.record',
    'settings.update', 'settings.logo'));
GO
ALTER TABLE dbo.shop_details DROP CONSTRAINT IF EXISTS FK_shop_details_price_list;
GO
UPDATE dbo.shop_details SET price_list_id = NULL WHERE price_list_id IS NOT NULL;
GO
DROP TABLE IF EXISTS order_book.price_list_items;
GO
DROP TABLE IF EXISTS order_book.price_lists;
GO
