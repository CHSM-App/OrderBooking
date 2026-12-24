-- Rollback 026_expense_claims. Refuses while claims exist.
IF OBJECT_ID('order_book.expense_claims') IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.expense_claims)
    THROW 50026, 'Cannot roll back 026_expense_claims: claims exist.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type LIKE 'expense.%')
    THROW 50026, 'Cannot restore CK_audit_logs_event_type: audit_logs has expense.* rows.', 1;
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
    'purchase.create', 'purchase.update', 'purchase.delete'));
GO
DROP TABLE IF EXISTS order_book.expense_claims;
GO
