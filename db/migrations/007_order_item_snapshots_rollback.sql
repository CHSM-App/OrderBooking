-- Rollback 007_order_item_snapshots.
IF COL_LENGTH('order_book.order_items', 'product_name') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN product_name;
GO
IF COL_LENGTH('order_book.order_items', 'measuring_unit') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN measuring_unit;
GO
IF COL_LENGTH('order_book.order_items', 'available_unit') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN available_unit;
GO
