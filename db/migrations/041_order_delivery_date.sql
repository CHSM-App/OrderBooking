-- 041_order_delivery_date: the day a booked order is to be delivered (a
-- future order), set when booking and changed later by the admin or the SO
-- who took it. NULL = no date. Used by: src/lib/orderInput.js,
-- src/services/orders.js (insertOrder, reschedule, deliveryDays, the order JSON).
IF COL_LENGTH('order_book.orders', 'delivery_date') IS NULL
    ALTER TABLE order_book.orders ADD delivery_date DATE NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_delivery_date')
    CREATE INDEX IX_orders_delivery_date ON order_book.orders (company_id, delivery_date) WHERE delivery_date IS NOT NULL;
GO
-- New audit event. Keep in sync with EVENTS in src/lib/audit.js.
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
    'quotation.create', 'quotation.convert', 'quotation.cancel',
    'beat.save', 'beat.delete', 'target.save', 'target.delete', 'scheme.save', 'scheme.delete',
    'dispatch.create', 'dispatch.deliver', 'dispatch.close', 'order.approve', 'order.reject',
    'order.reschedule'));
GO
