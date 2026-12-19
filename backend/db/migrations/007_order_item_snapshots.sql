-- 007_order_item_snapshots: freeze product labels on order lines.
-- Why: order lines only held product_id, and deleting/renaming a product
-- changed or hid past orders. Used by: src/services/orders.js, which writes
-- these at sale time and reads them in preference to the live product.
IF COL_LENGTH('order_book.order_items', 'product_name') IS NULL
    ALTER TABLE order_book.order_items ADD product_name NVARCHAR(100) NULL;
GO
IF COL_LENGTH('order_book.order_items', 'measuring_unit') IS NULL
    ALTER TABLE order_book.order_items ADD measuring_unit NVARCHAR(50) NULL;
GO
IF COL_LENGTH('order_book.order_items', 'available_unit') IS NULL
    ALTER TABLE order_book.order_items ADD available_unit DECIMAL(10, 2) NULL;
GO
-- Backfill from the live catalogue for existing lines.
UPDATE oi
SET product_name   = COALESCE(oi.product_name, p.product_name),
    measuring_unit = COALESCE(oi.measuring_unit, ps.measuring_unit),
    available_unit = COALESCE(oi.available_unit, ps.available_unit)
FROM order_book.order_items oi
LEFT JOIN dbo.products p          ON p.product_id = oi.product_id
LEFT JOIN dbo.product_subitems ps ON ps.sub_item_id = oi.sub_item_id
WHERE oi.product_name IS NULL OR oi.measuring_unit IS NULL OR oi.available_unit IS NULL;
GO
