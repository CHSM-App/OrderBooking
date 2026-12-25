-- Rollback 025_batches. Refuses while batches exist.
IF OBJECT_ID('order_book.stock_batches') IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.stock_batches)
    THROW 50025, 'Cannot roll back 025_batches: stock batches exist.', 1;
GO
ALTER TABLE order_book.stock_movements DROP CONSTRAINT IF EXISTS FK_stock_movements_batch;
GO
DROP TABLE IF EXISTS order_book.stock_batches;
GO
