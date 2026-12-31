-- Rollback 042_order_source_phone. Phone orders become field orders.
UPDATE order_book.orders SET source = 'field' WHERE source = 'phone';
GO
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS CK_orders_source;
GO
ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT CK_orders_source
    CHECK (source IN ('field', 'portal', 'quotation'));
GO
