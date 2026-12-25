-- Rollback 032_schemes.
IF COL_LENGTH('order_book.invoice_items', 'scheme_id') IS NOT NULL
    ALTER TABLE order_book.invoice_items DROP COLUMN scheme_id;
GO
IF COL_LENGTH('order_book.order_items', 'scheme_id') IS NOT NULL
    ALTER TABLE order_book.order_items DROP COLUMN scheme_id;
GO
DROP TABLE IF EXISTS order_book.schemes;
GO
