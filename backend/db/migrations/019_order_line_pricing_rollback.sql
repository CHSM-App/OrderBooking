-- Rollback 019_order_line_pricing. Discounts, tax and cancellations recorded
-- since are lost; order and line totals stay as they were saved.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type = 'order.cancel')
    THROW 50019, 'Cannot restore CK_audit_logs_event_type: audit_logs has order.cancel rows. Delete them first if you really mean to roll back.', 1;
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
    'settings.update', 'settings.logo',
    'price_list.save', 'price_list.delete'));
GO
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS CK_order_items_loose_qty;
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS DF_order_items_loose_qty;
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS DF_order_items_discount_pct;
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS DF_order_items_line_discount_amount;
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS DF_orders_order_discount_pct;
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS DF_orders_order_discount_amount;
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS DF_order_items_discount_amount;
ALTER TABLE order_book.order_items DROP CONSTRAINT IF EXISTS DF_order_items_tax_amount;
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS DF_orders_discount_amount;
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS DF_orders_tax_amount;
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS DF_orders_charges_amount;
GO
IF COL_LENGTH('order_book.order_items', 'line_discount_amount') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN line_discount_amount;
GO
IF COL_LENGTH('order_book.orders', 'order_discount_pct') IS NOT NULL
    ALTER TABLE order_book.orders DROP COLUMN order_discount_pct, order_discount_amount;
GO
IF COL_LENGTH('order_book.order_items', 'loose_qty') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN loose_qty, qty_per_box, list_price, discount_pct,
        discount_amount, tax_rate, hsn_code, taxable_amount, tax_amount;
GO
IF COL_LENGTH('order_book.orders', 'subtotal') IS NOT NULL
    ALTER TABLE order_book.orders DROP COLUMN subtotal, discount_amount, tax_amount, charges_amount,
        notes, cancelled_at, cancel_reason, invoice_id;
GO
