-- Rollback 040_order_price_list. Orders forget which list priced them (their
-- lines keep the prices).
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS FK_orders_price_list;
GO
IF COL_LENGTH('order_book.orders', 'price_list_id') IS NOT NULL
    ALTER TABLE order_book.orders DROP COLUMN price_list_id;
GO
